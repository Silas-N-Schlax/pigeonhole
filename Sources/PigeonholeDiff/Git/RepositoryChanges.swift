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
        let status = try await status()
        guard !status.hasConflicts else { throw GitFailure("Sort out the conflicts, then stage those files one by one") }
        // Plain "add -A" would also take in the repos the list leaves out.
        try await git.run(["add", "-A", "--", ":/"] + status.nested.map { ":(top,exclude,literal)" + $0 })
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
        let files = files.filter { !$0.isSubmodule }
        guard !files.isEmpty else { throw GitFailure("That’s a repo of its own, so discard its changes from there.") }
        if let marked = files.first(where: { !$0.isUntracked && [.added, .renamed].contains($0.status) }) {
            // From "git add -N". Git holds no contents to put back.
            throw GitFailure("\(marked.name) is only marked to be added. Stage it first.")
        }
        let tracked = files.filter { !$0.isUntracked }.map(\.path)
        for path in tracked { try checkRoom(for: path) }
        let paths = files.flatMap { [$0.path, $0.oldPath].compactMap { $0 } }
        // Any folder still in the way has nothing in it.
        let before = try snapshot(paths).mapValues { $0 == .folder ? .missing : $0 }
        do {
            if !tracked.isEmpty {
                try await git.run(["checkout-index", "-f", "-q", "-z", "--stdin"], input: Data(tracked.joined(separator: "\0").utf8))
            }
            for file in files where file.isUntracked {
                try FileManager.default.removeItem(at: directory.appendingPathComponent(file.path))
                pruneFolders(above: file.path)
            }
        } catch {
            // Stopping halfway would leave no way back.
            for (path, file) in before { try? file.write(to: directory.appendingPathComponent(path)) }
            throw error
        }
        return try restore(before, unlessChangedFrom: try snapshot(paths))
    }

    /// Git doesn't keep empty folders, so neither does taking a file out.
    private func pruneFolders(above path: String) {
        var folder = FilePath.folder(path)
        while !folder.isEmpty, rmdir(directory.appendingPathComponent(folder).path) == 0 { folder = FilePath.folder(folder) }
    }

    /// Git clears whatever is in the way of a file it brings back, which
    /// could be work it isn't tracking.
    private func checkRoom(for path: String) throws {
        var parts = path.split(separator: "/").map(String.init)
        var isParent = false
        while !parts.isEmpty {
            let place = parts.joined(separator: "/")
            let url = directory.appendingPathComponent(place)
            let now = try FileSnapshot(url)
            if now == .folder, !isParent, try FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty {
                parts.removeLast()
                isParent = true
                continue
            }
            if isParent ? now != .missing && now != .folder : now == .folder {
                throw GitFailure("“\(place)” is now a \(isParent ? "file" : "folder"). Move it out of the way first.")
            }
            parts.removeLast()
            isParent = true
        }
    }

    public func discard(_ change: Change, of file: FileDiff) async throws -> Undo {
        let before = try snapshot([file.path])
        try await apply(change, of: file, reversed: true, flags: [])
        return try restore(before, unlessChangedFrom: try snapshot([file.path]))
    }

    private func snapshot(_ paths: [String]) throws -> [String: FileSnapshot] {
        try Dictionary(paths.map { ($0, try FileSnapshot(directory.appendingPathComponent($0))) }, uniquingKeysWith: { $1 })
    }

    private func restore(_ before: [String: FileSnapshot], unlessChangedFrom after: [String: FileSnapshot]) throws -> Undo {
        // An undo that does nothing would push out the one that matters.
        guard before != after else { throw GitFailure("There was nothing left to discard") }
        return Undo {
            guard try snapshot(Array(after.keys)) == after else {
                throw GitFailure("Those files changed since, so undoing would lose newer work.")
            }
            for (path, file) in before { try file.write(to: directory.appendingPathComponent(path)) }
        }
    }

    // MARK: - Committing

    /// Commits what's staged, or everything when nothing is. Finishing a
    /// merge has no undo: git forgets what was being merged.
    public func commit(_ message: String) async throws -> Undo? {
        async let (now, before, merging) = (status(), position(), isMerging())
        let (status, was, isMerging) = try await (now, before, merging)
        guard !status.hasConflicts else { throw GitFailure("Sort out the conflicts and stage those files first") }
        let takesAll = status.staged.isEmpty && !isMerging
        do {
            if takesAll { try await stageAll() }
            try await git.run(["commit", "-q", "-F", "-"], input: Data(message.utf8))
        } catch {
            if takesAll { try? await putBack(was) }
            throw error
        }
        if isMerging { return nil }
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
        guard was.tree != nil else { throw GitFailure("Finish the conflict first") }
        let message = try await git.run(["log", "-1", "--format=%B", "HEAD"]).line
        let parents = try await git.run(["log", "-1", "--format=%P", "HEAD"]).line.split(separator: " ")
        guard parents.count < 2 else { throw GitFailure("The last commit is a merge, so it can’t be undone here") }
        if parents.isEmpty {
            // Deleting HEAD itself would leave no repo at all.
            guard was.branch != nil else { throw GitFailure("No branch is checked out, so the first commit has to stay") }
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
        guard try await !isPushed("HEAD") else { throw GitFailure("The last commit is already pushed") }
    }

    private func isPushed(_ commit: String) async throws -> Bool {
        try await !git.run(["for-each-ref", "--count=1", "--contains", commit, "refs/remotes"]).line.isEmpty
    }

    func isMerging() async throws -> Bool {
        let names = ["MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-merge", "rebase-apply"]
        return try await git.run(["rev-parse", "--path-format=absolute"] + names.flatMap { ["--git-path", $0] }).text
            .split(separator: "\n").contains { FileManager.default.fileExists(atPath: String($0)) }
    }

    private func head() async throws -> String? {
        let output = try await git.attempt(["rev-parse", "--verify", "--quiet", "HEAD"])
        return output.status == 0 ? output.line : nil
    }

    private struct Position: Sendable {
        /// Nil while HEAD is detached.
        let branch: String?
        let head: String?
        /// The staged files as a tree. Nil mid-conflict, when git can't
        /// write one.
        let tree: String?
        /// The index file itself, which also holds flags a tree doesn't.
        let index: Data?
    }

    private func position() async throws -> Position {
        async let written = git.attempt(["write-tree"])
        async let named = git.attempt(["symbolic-ref", "-q", "HEAD"])
        async let commit = head()
        async let file = indexFile()
        let (tree, branch, head, index) = try await (written, named, commit, file)
        return Position(
            branch: branch.status == 0 ? branch.line : nil, head: head,
            tree: tree.status == 0 ? tree.line : nil, index: try? Data(contentsOf: index)
        )
    }

    private func indexFile() async throws -> URL {
        URL(fileURLWithPath: try await git.run(["rev-parse", "--path-format=absolute", "--git-path", "index"]).line)
    }

    private func putBack(_ was: Position) async throws {
        guard was.tree != nil else { return }
        if let index = was.index {
            // The way git does it, so a git running elsewhere waits its turn.
            let file = try await indexFile()
            let lock = file.appendingPathExtension("lock")
            do { try index.write(to: lock, options: .withoutOverwriting) } catch {
                throw GitFailure("Another git command is running. Try again.")
            }
            guard rename(lock.path, file.path) == 0 else {
                try? FileManager.default.removeItem(at: lock)
                throw GitFailure("Couldn’t put the staged files back")
            }
        } else {
            try await git.run(["read-tree", "--empty"])
        }
        _ = try await git.attempt(["update-index", "-q", "--refresh"])
    }

    /// Moves HEAD and the index back, never the files, so whatever you've
    /// typed since stays.
    private func undo(to was: Position) async throws -> Undo {
        let now = try await position()
        return Undo {
            let current = try await position()
            guard current.branch == now.branch, current.head == now.head, current.tree == now.tree else {
                throw GitFailure("The branch has moved on, so that can’t be undone")
            }
            if let head = now.head, try await !isAncestor(head, of: was.head), try await isPushed(head) {
                throw GitFailure("That commit is already pushed, so it can’t be undone")
            }
            if let head = was.head {
                // An empty old value would mean "must not exist yet".
                let expected = now.head ?? String(repeating: "0", count: head.count)
                try await git.run(["update-ref", "-m", "pigeonhole: undo", "HEAD", head, expected])
            } else if let head = now.head {
                try await git.run(["update-ref", "-d", "HEAD", head])
            }
            try await putBack(was)
        }
    }

    private func isAncestor(_ commit: String, of other: String?) async throws -> Bool {
        guard let other else { return false }
        return try await git.attempt(["merge-base", "--is-ancestor", commit, other]).status == 0
    }

    // MARK: - Stashing

    public func stash(named name: String) async throws -> Undo {
        guard try await head() != nil else { throw GitFailure("Stashing needs a first commit to go back to") }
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
        let output = try await git.attempt(["push", "-q", "-u", remote, "refs/heads/\(branch):refs/heads/\(branch)"])
        guard output.status != 0 else { return }
        // Hooks and branch rules refuse pushes too, for their own reasons.
        if ["non-fast-forward", "fetch first"].contains(where: output.errors.contains) {
            throw GitFailure("GitHub has commits you don’t. Pull first, then push.")
        }
        throw GitFailure(GitRunner.summary(of: output))
    }

    public func pull(branch: String) async throws {
        guard let (remote, ref) = await remoteBranch(for: branch) else { throw GitFailure("This branch isn’t on GitHub yet") }
        if let start = try await rebuiltFrom(remote: remote, ref: ref) {
            let output = try await git.attempt(["rebase", "-q", "--autostash", "--onto", ref, start])
            if try await status().hasConflicts { throw GitFailure("Pulled, with conflicts to sort out") }
            if output.status != 0 { throw GitFailure(GitRunner.summary(of: output)) }
            return
        }
        // Git won't guess between merging and rebasing without being told.
        let rebase = try await git.attempt(["config", "pull.rebase"]).status == 0
        let fastForward = try await git.attempt(["config", "pull.ff"]).status == 0
        let output = try await git.attempt(["pull", "-q"] + (rebase || fastForward ? [] : ["--no-rebase"]) + [remote, branch])
        // Even a pull that worked can conflict, bringing back an autostash.
        if try await status().hasConflicts { throw GitFailure("Pulled, with conflicts to sort out") }
        guard output.status != 0 else { return }
        throw GitFailure(GitRunner.summary(of: output))
    }

    /// Merging part of a stack has GitHub rebuild the branches above it. Pulling
    /// one the usual way would bring every old commit back beside its new copy,
    /// so this finds where your own commits start, to move only those.
    private func rebuiltFrom(remote: String, ref: String) async throws -> String? {
        let fetched = try await git.attempt(["fetch", "-q", remote])
        guard fetched.status == 0 else { throw GitFailure(GitRunner.summary(of: fetched)) }
        let shared = try await git.attempt(["merge-base", ref, "HEAD"])
        // Where the remote's copy used to be, from git's own log of it.
        let start = try await git.attempt(["merge-base", "--fork-point", ref, "HEAD"])
        return start.status == 0 && !start.line.isEmpty && start.line != shared.line ? start.line : nil
    }

    /// Git reads `*` and `[` in a path as a pattern unless told not to.
    static func literal(_ path: String) -> String { ":(top,literal)" + path }
}

/// A file as it was: its bytes and permissions, where a link pointed, or
/// that it wasn't there. A folder is only noted, never kept or replaced.
enum FileSnapshot: Equatable, Sendable {
    case missing, folder
    case file(Data, permissions: Int)
    case link(String)

    init(_ url: URL) throws {
        let files = FileManager.default
        if let target = try? files.destinationOfSymbolicLink(atPath: url.path) {
            self = .link(target)
            return
        }
        guard let attributes = try? files.attributesOfItem(atPath: url.path) else {
            self = .missing
            return
        }
        switch attributes[.type] as? FileAttributeType {
        case .typeRegular: break
        case .typeDirectory:
            self = .folder
            return
        default: throw GitFailure("“\(url.lastPathComponent)” isn’t an ordinary file")
        }
        self = .file(try Data(contentsOf: url), permissions: attributes[.posixPermissions] as? Int ?? 0o644)
    }

    func write(to url: URL) throws {
        let files = FileManager.default
        guard self != .folder else { return }
        if let there = try? files.attributesOfItem(atPath: url.path) {
            guard there[.type] as? FileAttributeType != .typeDirectory else {
                throw GitFailure("“\(url.lastPathComponent)” is a folder now, so it was left alone")
            }
            try files.removeItem(at: url)
        }
        guard self != .missing else { return }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        switch self {
        case .missing, .folder: break
        case .file(let data, let permissions):
            try data.write(to: url)
            try files.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        case .link(let target):
            try files.createSymbolicLink(atPath: url.path, withDestinationPath: target)
        }
    }
}
