import Foundation

/// The two lists in the side panel: what the next commit holds, and what
/// it doesn't yet.
public enum ChangeSide: String, Sendable, Hashable {
    case staged, work
}

public enum FileStatus: String, Sendable, Hashable {
    case added = "A", modified = "M", deleted = "D", renamed = "R", conflicted = "!"

    init(code: Character) {
        switch code {
        case "A", "C": self = .added
        case "D": self = .deleted
        case "R": self = .renamed
        default: self = .modified
        }
    }
}

public struct ChangedFile: Identifiable, Hashable, Sendable {
    public let path: String
    public let oldPath: String?
    public let status: FileStatus
    public let side: ChangeSide
    public let isUntracked: Bool
    /// A repo inside this one, whose files are its own business.
    public let isSubmodule: Bool
    /// A file that became a link, or the other way round.
    public let isNewKind: Bool

    public init(
        path: String, oldPath: String? = nil, status: FileStatus, side: ChangeSide, isUntracked: Bool = false,
        isSubmodule: Bool = false, isNewKind: Bool = false
    ) {
        self.path = path
        self.oldPath = oldPath
        self.status = status
        self.side = side
        self.isUntracked = isUntracked
        self.isSubmodule = isSubmodule
        self.isNewKind = isNewKind
    }

    /// A patch only carries lines, so for these one change means the file:
    /// taking the lines out of a deleted file would leave an empty one.
    public var isAllOrNothing: Bool { isUntracked || isSubmodule || isNewKind || [.added, .deleted, .conflicted].contains(status) }

    public var id: String { "\(side.rawValue)|\(path)" }
    public var name: String { FilePath.name(path) }
    public var folder: String { FilePath.folder(path) }
}

public enum FilePath {
    public static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
    public static func folder(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
}

public struct RepoStatus: Equatable, Sendable {
    /// Nil while HEAD is detached.
    public var branch: String?
    /// While HEAD is detached, the pushed branch its commit belongs to.
    /// For showing only: there's still nothing to commit to or push.
    public var detachedFrom: String?
    /// Nil before the first commit.
    public var head: String?
    public var upstream: String?
    public var staged: [ChangedFile] = []
    public var work: [ChangedFile] = []
    /// Untracked repos and worktrees inside this folder. Never listed, and
    /// never to be added by accident.
    var nested: [String] = []

    public init() {}

    public var branchLabel: String { branch ?? detachedFrom ?? "detached HEAD" }
    public var isClean: Bool { staged.isEmpty && work.isEmpty }
    public var hasConflicts: Bool { work.contains { $0.status == .conflicted } }

    /// Files touched, counting one that is in both lists once.
    public var fileCount: Int { Set((staged + work).map(\.path)).count }

    static let arguments = ["status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all", "--find-renames"]

    /// Reads `git status --porcelain=v2 -z`, where a rename's old path is
    /// the next field along.
    static func parse(_ data: Data) -> RepoStatus {
        var status = RepoStatus()
        let fields = data.split(separator: 0, omittingEmptySubsequences: true).map { String(decoding: $0, as: UTF8.self) }
        var index = 0
        while index < fields.count {
            let field = fields[index]
            index += 1
            switch field.first {
            case "#":
                let parts = field.split(separator: " ", maxSplits: 2).map(String.init)
                guard parts.count == 3 else { continue }
                switch parts[1] {
                case "branch.oid": status.head = parts[2] == "(initial)" ? nil : parts[2]
                case "branch.head": status.branch = parts[2] == "(detached)" ? nil : parts[2]
                case "branch.upstream": status.upstream = parts[2]
                default: break
                }
            case "1":
                let parts = field.split(separator: " ", maxSplits: 8).map(String.init)
                guard parts.count == 9 else { continue }
                status.add(code: parts[1], path: parts[8], oldPath: nil, isSubmodule: parts[2].hasPrefix("S"))
            case "2":
                let parts = field.split(separator: " ", maxSplits: 9).map(String.init)
                guard parts.count == 10, index < fields.count else { continue }
                status.add(code: parts[1], path: parts[9], oldPath: fields[index], isSubmodule: parts[2].hasPrefix("S"))
                index += 1
            case "u":
                let parts = field.split(separator: " ", maxSplits: 10).map(String.init)
                guard parts.count == 11 else { continue }
                status.work.append(ChangedFile(path: parts[10], status: .conflicted, side: .work))
            case "?":
                let path = String(field.dropFirst(2))
                // A folder means a nested repo, which isn't ours to add.
                guard !path.hasSuffix("/") else {
                    status.nested.append(String(path.dropLast()))
                    continue
                }
                status.work.append(ChangedFile(path: path, status: .added, side: .work, isUntracked: true))
            default: break
            }
        }
        let order: (ChangedFile, ChangedFile) -> Bool = { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        status.staged.sort(by: order)
        status.work.sort(by: order)
        return status
    }

    private mutating func add(code: String, path: String, oldPath: String?, isSubmodule: Bool) {
        guard let index = code.first, let tree = code.last else { return }
        if index != "." {
            let was = index == "R" ? oldPath : nil
            staged.append(ChangedFile(path: path, oldPath: was, status: FileStatus(code: index), side: .staged, isSubmodule: isSubmodule, isNewKind: index == "T"))
        }
        if tree != "." {
            let was = tree == "R" ? oldPath : nil
            work.append(ChangedFile(path: path, oldPath: was, status: FileStatus(code: tree), side: .work, isSubmodule: isSubmodule, isNewKind: tree == "T"))
        }
    }
}
