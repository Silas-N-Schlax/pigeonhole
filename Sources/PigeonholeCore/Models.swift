import Foundation

public enum CheckState: Equatable, Sendable {
    case passing, running, failing, none

    /// GitHub's `statusCheckRollup.state`, or nil when a commit has no checks.
    init(rollup: String?) {
        switch rollup {
        case "SUCCESS": self = .passing
        case "PENDING", "EXPECTED": self = .running
        case "FAILURE", "ERROR": self = .failing
        default: self = .none
        }
    }
}

public enum ReviewDecision: String, Equatable, Sendable {
    case approved = "APPROVED"
    case changesRequested = "CHANGES_REQUESTED"
    case reviewRequired = "REVIEW_REQUIRED"
}

/// Anything the owner and tag filters can sort: it lives in one repo.
public protocol RepoScoped {
    var owner: String { get }
    var fullRepo: String { get }
}

public struct PullRequest: Identifiable, Equatable, Sendable, RepoScoped {
    public let id: String
    public let number: Int
    public let title: String
    public let url: URL
    public let owner: String
    public let repo: String
    public let branch: String
    public let author: String
    public let isDraft: Bool
    public let updatedAt: Date
    public let reviewDecision: ReviewDecision?
    public let pendingReviewers: Int
    public let approvals: Int
    public let unresolvedThreads: Int
    public let checks: CheckState
    public let additions: Int
    public let deletions: Int
    /// The fork it comes from, as `owner/name`. Nil when it's no fork.
    public var fork: String?

    public var fullRepo: String { "\(owner)/\(repo)" }

    /// Where the branch really lives: a fork's "main" isn't your "main".
    public var head: String { (fork ?? fullRepo).lowercased() + ":" + branch }

    /// Whether a branch on this Mac, whose clone has that `Branch.key`, is
    /// this PR's. Yours may sit in a clone of the original and push to your
    /// fork, though that's never what its default branch is for.
    func isFrom(_ key: String, isDefault: Bool, viewer: String) -> Bool {
        if key == head { return true }
        guard fork != nil, !isDefault, author.caseInsensitiveCompare(viewer) == .orderedSame else { return false }
        return key == Branch.key(owner: owner, repo: repo, name: branch)
    }
}

/// A branch of yours in a local clone that has no PR yet: still on your
/// machine, or pushed but never opened.
public struct Branch: Identifiable, Equatable, Sendable, RepoScoped {
    public let owner: String
    public let repo: String
    public let name: String
    public let directory: URL
    public let updatedAt: Date
    public let isPushed: Bool
    /// Main, or whatever the repo calls it. Only here with work on it.
    public let isDefault: Bool

    public init(
        owner: String, repo: String, name: String, directory: URL,
        updatedAt: Date, isPushed: Bool, isDefault: Bool = false
    ) {
        self.owner = owner
        self.repo = repo
        self.name = name
        self.directory = directory
        self.updatedAt = updatedAt
        self.isPushed = isPushed
        self.isDefault = isDefault
    }

    public var key: String { Branch.key(owner: owner, repo: repo, name: name) }
    /// Two clones can both have edits on main, and each gets a card.
    public var id: String { isDefault ? "\(key)@\(directory.path)" : key }
    public var fullRepo: String { "\(owner)/\(repo)" }

    /// GitHub's compare page, which offers to open the PR. Nil until pushed.
    public var url: URL? {
        guard isPushed,
              let path = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://github.com/\(owner)/\(repo)/compare/\(path)")
    }

    /// Lowercased because a clone's remote URL needn't match GitHub's case.
    public static func key(owner: String, repo: String, name: String) -> String {
        "\(owner)/\(repo)".lowercased() + ":" + name
    }
}

/// One card on the board, whichever kind it is.
public enum BoardItem: Identifiable, Equatable, Sendable, RepoScoped {
    case pullRequest(PullRequest)
    case branch(Branch)

    public var id: String {
        switch self {
        case .pullRequest(let pr): pr.id
        case .branch(let branch): branch.id
        }
    }

    public var title: String {
        switch self {
        case .pullRequest(let pr): pr.title
        case .branch(let branch): branch.name
        }
    }

    public var branchName: String {
        switch self {
        case .pullRequest(let pr): pr.branch
        case .branch(let branch): branch.name
        }
    }

    var head: String {
        switch self {
        case .pullRequest(let pr): pr.head
        case .branch(let branch): branch.key
        }
    }

    public var owner: String {
        switch self {
        case .pullRequest(let pr): pr.owner
        case .branch(let branch): branch.owner
        }
    }

    public var fullRepo: String {
        switch self {
        case .pullRequest(let pr): pr.fullRepo
        case .branch(let branch): branch.fullRepo
        }
    }

    public var updatedAt: Date {
        switch self {
        case .pullRequest(let pr): pr.updatedAt
        case .branch(let branch): branch.updatedAt
        }
    }

    /// What Settings lists it as once hidden.
    var label: String {
        switch self {
        case .pullRequest(let pr): "\(pr.fullRepo)#\(pr.number) \(pr.title)"
        case .branch(let branch): "\(branch.fullRepo) · \(branch.name)"
        }
    }
}

/// One fetch's worth of PRs. `viewer` is the signed-in login, which is how
/// "Personal" tells your own repos from everyone else's.
public struct Board: Equatable, Sendable {
    public let viewer: String
    public let mine: [PullRequest]
    public let reviews: [PullRequest]
    /// `Branch.key`s of your closed and merged PRs.
    public let closedHeads: Set<String>

    public init(viewer: String, mine: [PullRequest], reviews: [PullRequest], closedHeads: Set<String> = []) {
        self.viewer = viewer
        self.mine = mine
        self.reviews = reviews
        self.closedHeads = closedHeads
    }

    /// Every branch that has had a PR of yours, open or not.
    var heads: Set<String> { closedHeads.union(mine.flatMap { [$0.head, Branch.key(owner: $0.owner, repo: $0.repo, name: $0.branch)] }) }
}

/// Repos offered in the tag picker, as `owner/name`, newest push first
/// within each owner.
public struct RepoCatalog: Equatable, Sendable {
    public var repos: [String]

    public static let empty = RepoCatalog(repos: [])

    public init(repos: [String]) {
        var seen = Set<String>()
        self.repos = repos.filter { seen.insert($0.lowercased()).inserted }
    }

    public var isEmpty: Bool { repos.isEmpty }

    /// Folds in repos seen on PRs and local clones, so one GitHub's lists
    /// leave out can still be tagged.
    func adding(_ more: [String]) -> RepoCatalog {
        RepoCatalog(repos: repos + more)
    }

    /// Your own account first, then everyone else alphabetically.
    public func owners(viewer: String) -> [String] {
        let all = Set(repos.map(Self.owner(of:)))
        let others = all.filter { $0.caseInsensitiveCompare(viewer) != .orderedSame }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return all.contains { $0.caseInsensitiveCompare(viewer) == .orderedSame } ? [viewer] + others : others
    }

    /// Every word has to appear, so "role portal" finds RoleModel/sayfa_portal.
    public static func matches(_ repo: String, query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { repo.localizedCaseInsensitiveContains($0) }
    }

    public static func owner(of repo: String) -> String {
        String(repo.prefix { $0 != "/" })
    }
}

func plural(_ count: Int, _ word: String) -> String {
    "\(count) \(word)\(count == 1 ? "" : "s")"
}
