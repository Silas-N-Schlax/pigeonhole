import Foundation

/// A folder with a branch checked out in it: a clone, or one of its
/// worktrees.
public struct Checkout: Identifiable, Equatable, Sendable {
    public let directory: URL
    public let owner: String
    public let repo: String
    public let branch: String
    public let isDefaultBranch: Bool
    public let changedFiles: Int
    /// When its newest uncommitted file was last saved.
    public let changedAt: Date?

    public init(
        directory: URL, owner: String, repo: String, branch: String,
        isDefaultBranch: Bool = false, changedFiles: Int = 0, changedAt: Date? = nil
    ) {
        self.directory = directory
        self.owner = owner
        self.repo = repo
        self.branch = branch
        self.isDefaultBranch = isDefaultBranch
        self.changedFiles = changedFiles
        self.changedAt = changedAt
    }

    public var id: String { directory.path }

    /// Reads `git worktree list --porcelain`, skipping the bare and
    /// missing ones. A detached one has no branch.
    static func worktrees(_ text: String) -> [(directory: URL, branch: String?)] {
        text.components(separatedBy: "\n\n").compactMap { block in
            var (path, branch): (String?, String?)
            for line in block.split(separator: "\n") {
                if line.hasPrefix("worktree ") { path = String(line.dropFirst(9)) }
                if line.hasPrefix("branch refs/heads/") { branch = String(line.dropFirst(18)) }
                if line == "bare" || line.hasPrefix("prunable") { return nil }
            }
            guard let path else { return nil }
            return (URL(fileURLWithPath: path, isDirectory: true), branch)
        }
    }

    static func branchName(_ ref: String) -> String {
        for prefix in ["refs/remotes/origin/", "refs/heads/"] where ref.hasPrefix(prefix) {
            return String(ref.dropFirst(prefix.count))
        }
        return ref
    }

    /// Every checkout of one clone. Only reads.
    public static func all(of clone: URL, owner: String, repo: String) async -> [Checkout] {
        let repository = Repository(directory: clone)
        guard let list = try? await repository.git.run(["worktree", "list", "--porcelain"]).text else { return [] }
        let base = await repository.baseRef().map(Self.branchName)
        var found: [Checkout] = []
        for tree in worktrees(list) {
            guard let status = try? await Repository(directory: tree.directory).status(),
                  let branch = tree.branch ?? status.detachedFrom else { continue }
            let dates = (status.staged + status.work).compactMap { file -> Date? in
                let path = tree.directory.appendingPathComponent(file.path).path
                return (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            }
            found.append(Checkout(
                directory: tree.directory, owner: owner, repo: repo, branch: branch,
                isDefaultBranch: branch == base, changedFiles: status.fileCount,
                changedAt: dates.max()
            ))
        }
        return found
    }
}
