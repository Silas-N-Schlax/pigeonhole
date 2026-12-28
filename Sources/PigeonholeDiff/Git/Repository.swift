import Foundation

public struct Commit: Identifiable, Equatable, Sendable {
    public let id: String
    public let shortID: String
    public let subject: String
    /// The rest of the message, under the first line.
    public let body: String
    public let author: String
    public let email: String
    public let date: Date
    public let parents: [String]
    /// On GitHub already, so rewriting it would need a force push.
    public var isPushed: Bool
    /// Part of the branch, rather than of what it was cut from.
    public var isOwn: Bool

    public init(
        id: String, shortID: String, subject: String, body: String = "", author: String, email: String,
        date: Date, parents: [String] = [], isPushed: Bool, isOwn: Bool
    ) {
        self.id = id
        self.shortID = shortID
        self.subject = subject
        self.body = body
        self.author = author
        self.email = email
        self.date = date
        self.parents = parents
        self.isPushed = isPushed
        self.isOwn = isOwn
    }
}

public struct Stash: Identifiable, Equatable, Sendable {
    /// The stash's commit. Its `stash@{n}` moves whenever another is added.
    public let id: String
    public let name: String
    public let date: Date
}

/// How far the branch is from its copy on the remote.
public struct SyncState: Equatable, Sendable {
    public var incoming: [Commit] = []
    public var outgoing: [Commit] = []
    public var isPublished = false

    public init() {}
}

/// One checked-out folder, and everything the diff window does to it.
public struct Repository: Sendable {
    public let git: GitRunner
    public var directory: URL { git.directory }

    public init(directory: URL) { git = GitRunner(directory: directory) }

    // MARK: - Reading

    public func status() async throws -> RepoStatus {
        var status = RepoStatus.parse(try await git.run(RepoStatus.arguments).data)
        if status.branch == nil, status.head != nil { status.detachedFrom = await nearestPushedBranch() }
        return status
    }

    /// The branch on GitHub whose last commit HEAD is on, give or take
    /// commits not pushed yet. A worktree made from `origin/x` has no
    /// branch of its own to go by. An older branch further down is no
    /// match, since HEAD has moved on from it.
    private func nearestPushedBranch() async -> String? {
        guard let base = await baseRef(),
              let unpushed = try? await git.run(["rev-list", "--count", "--first-parent", "HEAD", "--not", "--remotes=origin"]).line,
              let refs = try? await git.run([
                  "for-each-ref", "--points-at", "HEAD~\(unpushed)", "--no-merged", base, "--format=%(refname)", "refs/remotes/origin",
              ]).text else { return nil }
        return refs.split(separator: "\n").map { Checkout.branchName(String($0)) }.first { $0 != "HEAD" }
    }

    /// The whole file with its changes marked, or just the lines around
    /// them when the file is too big to be worth it.
    public func diff(_ file: ChangedFile) async throws -> FileDiff {
        if file.isUntracked { return try untrackedDiff(file.path) }
        let paths = ["--"] + [file.oldPath, file.path].compactMap { $0 }.map(Self.literal)
        // A conflict has no single "before" in the index, so show it
        // against the last commit.
        let from = file.status == .conflicted ? ["HEAD"] : file.side == .staged ? ["--cached"] : []
        let files = try await diffs(["diff"] + from, paths: paths)
        var diff = files.first { $0.path == file.path } ?? FileDiff(path: file.path)
        diff.status = file.status
        return diff
    }

    private func diffs(_ command: [String], paths: [String] = []) async throws -> [FileDiff] {
        func read(context: Int) async throws -> Data {
            try await git.run(command + Self.diffFlags + ["-U\(context)"] + paths).data
        }
        let whole = try await read(context: DiffLimits.wholeFile)
        if whole.count <= DiffLimits.wholeBytes { return DiffParser.parse(whole) }
        let short = DiffParser.parse(try await read(context: DiffLimits.shortContext))
        let sections = DiffParser.sections(whole)
        guard sections.count == short.count else { return short }
        // One bundle or lockfile shouldn't cost every other file its view.
        var room = DiffLimits.wholeBytes
        return zip(short, sections).map { file, section in
            guard section.count <= DiffLimits.wholeFileBytes, section.count <= room else { return file }
            room -= section.count
            return DiffParser.parse(section).first ?? file
        }
    }

    /// Whatever your git config says about diffs is for your terminal, and
    /// would break the parser here.
    static let diffFlags = [
        "--no-color", "--no-ext-diff", "--no-textconv", "--find-renames",
        "--src-prefix=a/", "--dst-prefix=b/", "--submodule=short",
    ]

    /// Built by hand: git only diffs files it's tracking.
    private func untrackedDiff(_ path: String) throws -> FileDiff {
        var diff = FileDiff(path: path)
        diff.status = .added
        let url = directory.appendingPathComponent(path)
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            diff.segments = [.change(Change(id: 0, added: [DiffLine(bytes: Data(target.utf8), old: nil, new: 1)]))]
            return diff
        }
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard size <= DiffLimits.wholeBytes else {
            diff.isBinary = true
            return diff
        }
        let data = try Data(contentsOf: url)
        if data.prefix(8_000).contains(0) {
            diff.isBinary = true
            return diff
        }
        var pieces = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        let endsClean = pieces.last?.isEmpty == true
        if endsClean { pieces.removeLast() }
        var lines = pieces.enumerated().map { DiffLine(bytes: Data($1), old: nil, new: $0 + 1) }
        if !endsClean, !lines.isEmpty { lines[lines.count - 1].endsWithoutNewline = true }
        if !lines.isEmpty { diff.segments = [.change(Change(id: 0, added: lines))] }
        return diff
    }

    /// The branch this one was cut from, as something git can resolve.
    public func baseRef(named name: String? = nil) async -> String? {
        var candidates = [name.map { "refs/remotes/origin/\($0)" }, name.map { "refs/heads/\($0)" }].compactMap { $0 }
        if name == nil {
            if let head = try? await git.run(["symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"]).line, !head.isEmpty {
                candidates.append(head)
            }
            candidates += ["origin/main", "origin/master"].map { "refs/remotes/\($0)" }
            candidates += ["refs/heads/main", "refs/heads/master"]
        }
        for candidate in candidates where await exists(candidate) { return candidate }
        return nil
    }

    /// What a branch without a PR was cut from: the default branch, unless
    /// it started from another one that isn't merged yet. Counting that
    /// one's commits as its own could show you the whole codebase.
    public func forkRef(of branch: String) async -> String? {
        let main = await baseRef()
        guard let main, Checkout.branchName(main) != branch,
              let start = await startingPoint(of: branch, main: main) else { return main }
        let tip = "refs/heads/\(branch)"
        guard let own = await commitCount(of: tip, since: start), let all = await commitCount(of: tip, since: main) else { return main }
        return own < all ? start : main
    }

    /// Where git's own log says the branch began. It only remembers
    /// branches made here, and only for so long.
    private func startingPoint(of branch: String, main: String) async -> String? {
        guard let log = try? await git.attempt(["reflog", "show", "--format=%H%x1f%gs", "refs/heads/\(branch)", "--"]), log.status == 0 else { return nil }
        for line in log.text.split(separator: "\n") {
            let fields = line.split(separator: "\u{1f}", maxSplits: 1).map(String.init)
            guard fields.count == 2, let mark = ["branch: Created from ", "branch: Reset to "].first(where: fields[1].hasPrefix) else { continue }
            let source = String(fields[1].dropFirst(mark.count))
            // Its own copy on GitHub, so it began before it got here.
            if source.hasSuffix("/" + branch) { return nil }
            if source != "HEAD", let ref = try? await git.attempt(["rev-parse", "--verify", "--quiet", "--symbolic-full-name", source]).line,
               ref.hasPrefix("refs/") {
                return Checkout.branchName(ref) == Checkout.branchName(main) ? nil : ref
            }
            return await isOnAnotherBranch(fields[0], than: [branch, Checkout.branchName(main)]) ? fields[0] : nil
        }
        return nil
    }

    /// Commits made on main by mistake and then moved to a new branch are
    /// only on those two, and still belong to the new one.
    private func isOnAnotherBranch(_ commit: String, than names: [String]) async -> Bool {
        guard let refs = try? await git.attempt(["for-each-ref", "--contains", commit, "--format=%(refname)", "refs/heads", "refs/remotes"]).text else { return false }
        return refs.split(separator: "\n").contains { ref in !names.contains { ref.hasSuffix("/" + $0) } }
    }

    private func commitCount(of ref: String, since base: String) async -> Int? {
        guard let output = try? await git.attempt(["rev-list", "--count", ref, "^" + base]), output.status == 0 else { return nil }
        return Int(output.line)
    }

    /// Your copy of a branch if you have one, or else GitHub's.
    public func reference(for branch: String) async -> String {
        let local = "refs/heads/\(branch)"
        return await exists(local) ? local : "refs/remotes/origin/\(branch)"
    }

    private func exists(_ ref: String) async -> Bool {
        (try? await git.attempt(["rev-parse", "--verify", "--quiet", ref + "^{commit}"]).status) == 0
    }

    public func mergeBase(_ one: String, _ other: String) async -> String? {
        guard let output = try? await git.attempt(["merge-base", one, other]), output.status == 0 else { return nil }
        return output.line
    }

    /// Where every branch and tag points. While this and HEAD hold still, so
    /// does the history, and reading it again would tell you nothing.
    public func refs() async throws -> String {
        try await git.run(["for-each-ref", "--format=%(refname) %(objectname) %(symref)"]).text
    }

    /// Newest first. Commits past `base` are the branch's own.
    public func history(of ref: String = "HEAD", base: String?) async throws -> [Commit] {
        guard await exists(ref) else { return [] }
        async let past = base == nil ? [] : ids([ref, "^" + base!])
        async let unpushed = ids([ref, "--not", "--remotes"])
        let (own, local) = try await (past, unpushed)
        let limit = max(own.count + DiffLimits.historyPastBase, DiffLimits.historyMinimum)
        return try await log([ref, "--max-count=\(limit)"]).map {
            var commit = $0
            commit.isOwn = own.contains($0.id)
            commit.isPushed = !local.contains($0.id)
            return commit
        }
    }

    private func ids(_ range: [String]) async throws -> Set<String> {
        Set(try await git.run(["rev-list", "--max-count=\(DiffLimits.history)"] + range).text.split(separator: "\n").map(String.init))
    }

    private func log(_ range: [String]) async throws -> [Commit] {
        let format = "--format=%H%x1f%h%x1f%an%x1f%ae%x1f%ct%x1f%P%x1f%s%x1f%b%x1e"
        return try await git.run(["log", "--no-show-signature", format] + range + ["--"]).text
            .split(separator: "\u{1e}").compactMap { record in
                let fields = record.trimmingCharacters(in: .newlines)
                    .split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
                guard fields.count >= 8 else { return nil }
                return Commit(
                    id: fields[0], shortID: fields[1], subject: fields[6],
                    body: fields[7].trimmingCharacters(in: .whitespacesAndNewlines), author: fields[2], email: fields[3],
                    date: Date(timeIntervalSince1970: TimeInterval(fields[4]) ?? 0),
                    parents: fields[5].split(separator: " ").map(String.init), isPushed: false, isOwn: false
                )
            }
    }

    /// Against its first parent, so a merge shows what it brought in.
    public func diff(of commit: Commit) async throws -> [FileDiff] {
        if let parent = commit.parents.first { return try await diffs(["diff", parent, commit.id]) }
        return try await diffs(["diff-tree", "--root", "--no-commit-id", "-p", "-r", commit.id])
    }

    public func diff(from base: String, to ref: String = "HEAD") async throws -> [FileDiff] {
        try await diffs(["diff", base, ref])
    }

    public func stashes() async throws -> [Stash] {
        try await git.run(["stash", "list", "--format=%H%x1f%ct%x1f%gs"]).text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\u{1f}", maxSplits: 2).map(String.init)
            guard fields.count == 3 else { return nil }
            return Stash(id: fields[0], name: Self.stashName(fields[2]), date: Date(timeIntervalSince1970: TimeInterval(fields[1]) ?? 0))
        }
    }

    /// "On main: Try two columns" is git's wording; the name is yours.
    static func stashName(_ subject: String) -> String {
        if subject.hasPrefix("WIP on ") { return "Unnamed, on " + subject.dropFirst(7).prefix { $0 != ":" } }
        if subject.hasPrefix("On "), let colon = subject.range(of: ": ") { return String(subject[colon.upperBound...]) }
        return subject
    }

    public func diff(of stash: Stash) async throws -> [FileDiff] {
        let tracked = try await diffs(["diff", stash.id + "^1", stash.id])
        // New files are kept in a third parent, when there were any.
        guard await exists(stash.id + "^3") else { return tracked }
        return tracked + (try await diffs(["diff-tree", "--root", "--no-commit-id", "-p", "-r", stash.id + "^3"]))
    }

    /// The branch's own copy on the remote. One cut from origin/main can
    /// have that as its upstream, which is not where its commits should go.
    func remoteBranch(for branch: String) async -> (remote: String, ref: String)? {
        let remote = (try? await git.attempt(["config", "branch.\(branch).remote"]))?.line
        let name = remote.flatMap { $0.isEmpty || $0 == "." ? nil : $0 } ?? "origin"
        let ref = "refs/remotes/\(name)/\(branch)"
        return await exists(ref) ? (name, ref) : nil
    }

    public func syncState(branch: String?) async throws -> SyncState {
        var state = SyncState()
        guard let branch, await exists("HEAD") else { return state }
        if let remote = await remoteBranch(for: branch) {
            state.isPublished = true
            async let incoming = log(["HEAD..\(remote.ref)", "--max-count=\(DiffLimits.history)"])
            async let outgoing = log(["\(remote.ref)..HEAD", "--max-count=\(DiffLimits.history)"])
            (state.incoming, state.outgoing) = try await (incoming, outgoing)
        } else {
            state.outgoing = try await log(["HEAD", "--not", "--remotes", "--max-count=\(DiffLimits.history)"])
        }
        return state
    }

    public func gitFolders() async throws -> [URL] {
        let lines = try await git.run(["rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir"]).text
        return Array(Set(lines.split(separator: "\n").map(String.init))).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Git's own draft of a merge commit's message, while one is underway.
    public func mergeMessage() async -> String? {
        guard let path = try? await git.run(["rev-parse", "--path-format=absolute", "--git-path", "MERGE_MSG"]).line,
              FileManager.default.fileExists(atPath: path), await exists("MERGE_HEAD"),
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("#") }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum DiffLimits {
    static let wholeFile = 1_000_000
    static let shortContext = 3
    /// Past this, reading whole files costs more than it shows.
    static let wholeBytes = 6_000_000
    static let wholeFileBytes = 1_000_000
    static let history = 500
    static let historyPastBase = 20
    static let historyMinimum = 50
}
