import Foundation

/// Puts something back the way it was. Throws when the repo has moved on
/// since and putting it back would lose newer work.
public struct Undo: Sendable {
    let action: @Sendable () async throws -> Void

    public func callAsFunction() async throws { try await action() }
}

extension Repository {
    // MARK: - Staging

    public func stage(_ file: ChangedFile) async throws {
        try await git.run(["add", "-A", "--", Self.literal(file.path)])
    }

    public func stageAll() async throws {
        try await git.run(["add", "-A"])
    }

    public func unstage(_ file: ChangedFile) async throws {
        try await unstage(paths: [file.oldPath, file.path].compactMap { $0 }.map(Self.literal))
    }

    public func unstageAll() async throws {
        try await unstage(paths: [":/"])
    }

    private func unstage(paths: [String]) async throws {
        if try await head() == nil {
            // Before the first commit there's nothing to reset to.
            try await git.run(["rm", "--cached", "-r", "-q", "-f", "--ignore-unmatch", "--"] + paths)
        } else {
            try await git.run(["reset", "-q", "HEAD", "--"] + paths)
        }
    }

    public func stage(_ change: Change, of file: FileDiff) async throws {
        try await apply(change, of: file, reversed: false, flags: ["--cached"])
    }

    public func unstage(_ change: Change, of file: FileDiff) async throws {
        try await apply(change, of: file, reversed: true, flags: ["--cached"])
    }

    private func apply(_ change: Change, of file: FileDiff, reversed: Bool, flags: [String]) async throws {
        guard let patch = ChangePatch(file: file, change: change.id, reversed: reversed) else { return }
        let arguments = ["apply", "--whitespace=nowarn"] + flags + (reversed ? ["--reverse"] : []) + ["-"]
        do {
            try await git.run(arguments, input: patch.data)
        } catch {
            throw GitFailure("\(FilePath.name(file.path)) changed while you were looking. Try again.")
        }
    }

    // MARK: - Discarding

    /// Puts files back to what's staged, and deletes ones git isn't
    /// tracking. The undo has their contents.
    public func discard(_ files: [ChangedFile]) async throws -> Undo {
        guard !files.contains(where: { $0.status == .conflicted }) else {
            throw GitFailure("Finish the conflict before discarding.")
        }
        let paths = files.flatMap { [$0.path, $0.oldPath].compactMap { $0 } }
        let before = try snapshot(paths)
        for file in files where file.isUntracked {
            try FileManager.default.removeItem(at: directory.appendingPathComponent(file.path))
        }
        let tracked = files.filter { !$0.isUntracked }.map(\.path)
        if !tracked.isEmpty {
            try await git.run(["checkout-index", "-f", "-q", "-z", "--stdin"], input: Data(tracked.joined(separator: "\0").utf8))
        }
        return restore(before, unlessChangedFrom: try snapshot(paths))
    }

    public func discard(_ change: Change, of file: FileDiff) async throws -> Undo {
        let before = try snapshot([file.path])
        try await apply(change, of: file, reversed: true, flags: [])
        return restore(before, unlessChangedFrom: try snapshot([file.path]))
    }

    private func snapshot(_ paths: [String]) throws -> [String: FileSnapshot] {
        try Dictionary(paths.map { ($0, try FileSnapshot(directory.appendingPathComponent($0))) }, uniquingKeysWith: { $1 })
    }

    private func restore(_ before: [String: FileSnapshot], unlessChangedFrom after: [String: FileSnapshot]) -> Undo {
        Undo {
            guard try snapshot(Array(after.keys)) == after else {
                throw GitFailure("Those files changed since, so undoing would lose newer work.")
            }
            for (path, file) in before { try file.write(to: directory.appendingPathComponent(path)) }
        }
    }

    // MARK: - Committing

    /// Commits what's staged, or everything when nothing is.
    public func commit(_ message: String) async throws -> Undo {
        let was = try await position()
        do {
            if try await status().staged.isEmpty, try await !isMerging() { try await stageAll() }
            try await git.run(["commit", "-q", "-F", "-"], input: Data(message.utf8))
        } catch {
            try? await putBack(was.index)
            throw error
        }
        return try await undo(to: was)
    }

    /// Folds what's staged into the last commit. A blank message keeps the
    /// old one.
    public func amend(message: String) async throws -> Undo {
        try await checkRewritable()
        let was = try await position()
        let isBlank = message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isBlank, try await status().staged.isEmpty { throw GitFailure("Stage something to amend first") }
        try await git.run(
            ["commit", "-q", "--amend"] + (isBlank ? ["--no-edit"] : ["-F", "-"]),
            input: isBlank ? nil : Data(message.utf8)
        )
        return try await undo(to: was)
    }

    /// Takes the last commit back off, leaving its changes staged. Returns
    /// its message too, ready to commit again.
    public func undoLastCommit() async throws -> (message: String, undo: Undo) {
        try await checkRewritable()
        let was = try await position()
        guard was.index != nil else { throw GitFailure("Finish the conflict first") }
        let message = try await git.run(["log", "-1", "--format=%B", "HEAD"]).line
        let parents = try await git.run(["log", "-1", "--format=%P", "HEAD"]).line.split(separator: " ")
        guard parents.count < 2 else { throw GitFailure("The last commit is a merge, so it can’t be undone here") }
        if parents.isEmpty {
            try await git.run(["update-ref", "-d", "HEAD", was.head ?? ""])
        } else {
            try await git.run(["reset", "-q", "--soft", "HEAD~1"])
        }
        return (message, try await undo(to: was))
    }

    /// Rewriting a pushed commit would need a force push, which the app
    /// never does.
    private func checkRewritable() async throws {
        guard try await head() != nil else { throw GitFailure("There’s no commit yet") }
        guard try await !isMerging() else { throw GitFailure("Finish the merge or rebase first") }
        let remotes = try await git.run(["for-each-ref", "--count=1", "--contains", "HEAD", "refs/remotes"]).line
        guard remotes.isEmpty else { throw GitFailure("The last commit is already pushed") }
    }

    func isMerging() async throws -> Bool {
        for name in ["MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-merge", "rebase-apply"] {
            let path = try await git.run(["rev-parse", "--path-format=absolute", "--git-path", name]).line
            if FileManager.default.fileExists(atPath: path) { return true }
        }
        return false
    }

    private func head() async throws -> String? {
        let output = try await git.attempt(["rev-parse", "--verify", "--quiet", "HEAD"])
        return output.status == 0 ? output.line : nil
    }

    private struct Position: Sendable {
        let head: String?
        /// The staged files as a tree. Nil mid-conflict, when git can't
        /// write one.
        let index: String?
    }

    private func position() async throws -> Position {
        let tree = try await git.attempt(["write-tree"])
        return Position(head: try await head(), index: tree.status == 0 ? tree.line : nil)
    }

    private func putBack(_ index: String?) async throws {
        guard let index else { return }
        try await git.run(["read-tree", index])
        _ = try await git.attempt(["update-index", "-q", "--refresh"])
    }

    /// Moves HEAD and the index back, never the files, so whatever you've
    /// typed since stays.
    private func undo(to was: Position) async throws -> Undo {
        let now = try await position()
        return Undo {
            let current = try await position()
            guard current.head == now.head, current.index == now.index else {
                throw GitFailure("The branch has moved on, so that can’t be undone")
            }
            if let head = was.head {
                // An empty old value would mean "must not exist yet".
                let expected = now.head ?? String(repeating: "0", count: head.count)
                try await git.run(["update-ref", "-m", "pigeonhole: undo", "HEAD", head, expected])
            } else if let head = now.head {
                try await git.run(["update-ref", "-d", "HEAD", head])
            }
            try await putBack(was.index)
        }
    }

    // MARK: - Stashing

    public func stash(named name: String) async throws -> Undo {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = try await stashes().first?.id
        try await git.run(["stash", "push", "-q", "--include-untracked"] + (label.isEmpty ? [] : ["-m", label]))
        guard let made = try await stashes().first, made.id != before else { throw GitFailure("Nothing to stash") }
        return Undo { try await unstash(made, keep: false) }
    }

    /// Brings a stash back. When that conflicts, git keeps the stash.
    public func unstash(_ stash: Stash, keep: Bool) async throws {
        let name = try await reference(to: stash)
        let verb = keep ? "apply" : "pop"
        // Restoring what was staged can fail where the files themselves
        // would go back fine.
        if try await git.attempt(["stash", verb, "-q", "--index", name]).status == 0 { return }
        let plain = try await git.attempt(["stash", verb, "-q", name])
        guard plain.status != 0 else { return }
        if try await status().hasConflicts {
            throw GitFailure("“\(stash.name)” came back with conflicts. The stash is still here.")
        }
        throw GitFailure(GitRunner.summary(of: plain))
    }

    public func drop(_ stash: Stash) async throws -> Undo {
        let subject = try await git.run(["log", "-1", "--format=%s", stash.id]).line
        try await git.run(["stash", "drop", "-q", try await reference(to: stash)])
        return Undo { try await git.run(["stash", "store", "-m", subject, stash.id]) }
    }

    private func reference(to stash: Stash) async throws -> String {
        guard let index = try await stashes().firstIndex(where: { $0.id == stash.id }) else {
            throw GitFailure("That stash is gone")
        }
        return "stash@{\(index)}"
    }

    // MARK: - The remote

    public func fetch() async throws {
        try await git.run(["fetch", "-q", "--prune", "origin"])
    }

    /// Always names both ends, so a branch that tracks origin/main can't
    /// push there by accident. Never forces.
    public func push(branch: String) async throws {
        let remote = await remoteBranch(for: branch)?.remote ?? "origin"
        do {
            try await git.run(["push", "-q", "-u", remote, "refs/heads/\(branch):refs/heads/\(branch)"])
        } catch let failure as GitFailure where failure.message.contains("rejected") || failure.message.contains("failed to push") {
            throw GitFailure("GitHub has commits you don’t. Pull first, then push.")
        }
    }

    public func pull(branch: String) async throws {
        guard let remote = await remoteBranch(for: branch)?.remote else { throw GitFailure("This branch isn’t on GitHub yet") }
        // Git won't guess between merging and rebasing without being told.
        let rebase = try await git.attempt(["config", "pull.rebase"]).status == 0
        let fastForward = try await git.attempt(["config", "pull.ff"]).status == 0
        let output = try await git.attempt(["pull", "-q"] + (rebase || fastForward ? [] : ["--no-rebase"]) + [remote, branch])
        guard output.status != 0 else { return }
        if try await status().hasConflicts { throw GitFailure("Pulled, with conflicts to sort out") }
        throw GitFailure(GitRunner.summary(of: output))
    }

    /// Git reads `*` and `[` in a path as a pattern unless told not to.
    private static func literal(_ path: String) -> String { ":(top,literal)" + path }
}

/// A file as it was: its bytes and permissions, where a link pointed, or
/// that it wasn't there.
enum FileSnapshot: Equatable, Sendable {
    case missing
    case file(Data, permissions: Int)
    case link(String)

    init(_ url: URL) throws {
        let files = FileManager.default
        if let target = try? files.destinationOfSymbolicLink(atPath: url.path) {
            self = .link(target)
            return
        }
        guard let attributes = try? files.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular else {
            self = .missing
            return
        }
        self = .file(try Data(contentsOf: url), permissions: attributes[.posixPermissions] as? Int ?? 0o644)
    }

    func write(to url: URL) throws {
        let files = FileManager.default
        if (try? files.attributesOfItem(atPath: url.path)) != nil { try files.removeItem(at: url) }
        guard self != .missing else { return }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        switch self {
        case .missing: break
        case .file(let data, let permissions):
            try data.write(to: url)
            try files.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        case .link(let target):
            try files.createSymbolicLink(atPath: url.path, withDestinationPath: target)
        }
    }
}
