import Foundation

/// PRs that build on each other, from the bottom one up. GitHub calls it a
/// stack once it's been made into one; until then it only could be.
public struct PullRequestStack: Equatable, Sendable {
    /// Nil while these PRs aren't a stack on GitHub yet.
    public let number: Int?
    /// Where the bottom one lands.
    public let base: String
    public let layers: [StackLayer]

    public init(number: Int?, base: String, layers: [StackLayer]) {
        self.number = number
        self.base = base
        self.layers = layers
    }

    /// Built on top of the rest, but not added to the stack.
    var loose: [StackLayer] { layers.filter { !$0.isStacked } }

    func layer(_ number: Int?) -> StackLayer? { layers.first { $0.number == number } }

    /// Everything that lands when `number` does: it and all below it still open.
    func landing(upTo number: Int?) -> [StackLayer] {
        guard let index = layers.firstIndex(where: { $0.number == number }), layers[index].isStacked else { return [] }
        return layers[...index].filter { $0.state != .merged }
    }

    /// As far up as nothing is in the way.
    var ready: [StackLayer] {
        Array(layers.filter { $0.isStacked && $0.state != .merged }.prefix { $0.standing == .ready })
    }
}

/// One PR in a stack: enough to list it, and to say what's holding it up.
public struct StackLayer: Identifiable, Equatable, Sendable {
    public enum Standing: Equatable, Sendable {
        case ready, merged, closed, draft, conflicts, changesRequested, failing, running, unreviewed, behind, checking, blocked
    }

    public let id: String
    public let number: Int
    public let title: String
    public let url: URL
    public let author: String
    public let branch: String
    public let base: String
    public let headCommit: String
    public let updatedAt: Date
    public let unresolved: Int
    public let checks: CheckState
    public let state: PullRequestDetails.State
    public let standing: Standing
    public var isStacked: Bool

    public init(
        id: String, number: Int, title: String, url: URL, author: String, branch: String, base: String, headCommit: String,
        updatedAt: Date = .now, state: PullRequestDetails.State = .open, isDraft: Bool = false,
        mergeable: PullRequestDetails.Mergeable = .yes, mergeState: String = "CLEAN", reviewDecision: ReviewDecision? = nil,
        checks: CheckState = .passing, unresolved: Int = 0, isStacked: Bool = true
    ) {
        self.id = id
        self.number = number
        self.title = title
        self.url = url
        self.author = author
        self.branch = branch
        self.base = base
        self.headCommit = headCommit
        self.updatedAt = updatedAt
        self.state = state
        self.checks = checks
        self.unresolved = unresolved
        self.isStacked = isStacked
        // A draft in a stack still comes back from GitHub as good to go.
        standing = switch state {
        case .merged: .merged
        case .closed: .closed
        case .open where isDraft: .draft
        case .open where mergeable == .conflicting || mergeState == "DIRTY": .conflicts
        case .open where reviewDecision == .changesRequested: .changesRequested
        case .open where mergeable == .unknown || mergeState == "UNKNOWN": .checking
        case .open where mergeState == "BEHIND": .behind
        case .open where mergeState == "BLOCKED":
            checks == .failing ? .failing : checks == .running ? .running : reviewDecision == .reviewRequired ? .unreviewed : .blocked
        case .open: .ready
        }
    }

    /// What's in the way of merging it, if anything.
    var blocker: String? {
        switch standing {
        case .ready, .merged: nil
        case .closed: "#\(number) is closed"
        case .draft: "#\(number) is still a draft"
        case .conflicts: "#\(number) has conflicts"
        case .changesRequested: "#\(number) had changes asked for"
        case .failing: "CI is failing on #\(number)"
        case .running: "CI is still running on #\(number)"
        case .unreviewed: "#\(number) needs a review"
        case .behind: "#\(number) needs the latest from \(base)"
        case .checking: "GitHub is still checking #\(number)"
        case .blocked: "A rule is blocking #\(number)"
        }
    }

    func pullRequest(owner: String, repo: String) -> PullRequest {
        PullRequest(
            id: id, number: number, title: title, url: url, owner: owner, repo: repo, branch: branch, author: author,
            isDraft: standing == .draft, updatedAt: updatedAt, reviewDecision: nil, pendingReviewers: 0, approvals: 0,
            unresolvedThreads: unresolved, checks: checks, additions: 0, deletions: 0
        )
    }
}

/// An open PR, down to what says which one it sits on.
struct StackLink: Equatable {
    let number: Int
    let head: String
    let base: String
    /// The stack it's in already.
    var stack: Int?

    /// The PRs in a row through `number`, bottom first. Where two build on
    /// the same one it stops, since a stack never branches.
    static func chain(through number: Int, in links: [StackLink]) -> [StackLink] {
        guard let start = links.first(where: { $0.number == number }) else { return [] }
        var chain = [start]
        while let below = only(links.filter { $0.head == chain[0].base }), !chain.contains(below) { chain.insert(below, at: 0) }
        while let above = only(links.filter { $0.base == chain[chain.count - 1].head }), !chain.contains(above) { chain.append(above) }
        return chain
    }

    private static func only(_ links: [StackLink]) -> StackLink? { links.count == 1 ? links[0] : nil }
}

public enum StackMergeOutcome: Sendable { case merged, queued }

extension StackLayer.Standing {
    var label: String {
        switch self {
        case .ready: "Ready"
        case .merged: "Merged"
        case .closed: "Closed"
        case .draft: "Draft"
        case .conflicts: "Has conflicts"
        case .changesRequested: "Changes asked for"
        case .failing: "CI failing"
        case .running: "CI running"
        case .unreviewed: "Needs a review"
        case .behind: "Behind"
        case .checking: "Checking"
        case .blocked: "Blocked"
        }
    }

    var symbol: String {
        switch self {
        case .ready: "checkmark"
        case .merged: "arrow.triangle.merge"
        case .closed, .failing, .conflicts: "xmark"
        case .draft: "pencil"
        case .changesRequested, .blocked: "minus"
        case .running, .checking: "ellipsis"
        case .unreviewed: "eye"
        case .behind: "arrow.down"
        }
    }

    /// Its color, as a place in the theme's tag palette.
    var slot: Int {
        switch self {
        case .ready: 3
        case .merged: 6
        case .closed, .failing, .conflicts, .changesRequested: 0
        case .draft, .running, .checking, .blocked, .behind: 2
        case .unreviewed: 5
        }
    }
}
