import Foundation
import PigeonholeDiff

public struct Person: Hashable, Sendable {
    public let login: String
    public let avatar: URL?

    public init(login: String, avatar: URL? = nil) {
        self.login = login
        self.avatar = avatar
    }

    /// GitHub's own name for an account that's been deleted.
    static let ghost = Person(login: "ghost")
}

public enum MergeMethod: String, CaseIterable, Identifiable, Sendable {
    case squash = "SQUASH", merge = "MERGE", rebase = "REBASE"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .squash: "Squash and merge"
        case .merge: "Create a merge commit"
        case .rebase: "Rebase and merge"
        }
    }

    public var blurb: String {
        switch self {
        case .squash: "Everything lands as one commit"
        case .merge: "Keeps every commit, plus a merge"
        case .rebase: "Keeps every commit, no merge"
        }
    }
}

public struct Comment: Identifiable, Equatable, Sendable {
    public let id: String
    public let author: Person
    public let body: String
    public let date: Date
    var images: ImageLinks

    init(id: String, author: Person, body: String, date: Date, images: ImageLinks = ImageLinks()) {
        self.images = images
        self.id = id
        self.author = author
        self.body = body
        self.date = date
    }
}

/// A conversation: on a line of code, or on the PR as a whole.
public struct CommentThread: Identifiable, Equatable, Sendable {
    public let id: String
    /// Nil for a comment on the PR itself.
    public let path: String?
    public let line: Int?
    /// On the old side of the diff, so `line` counts removed lines.
    public let isOnOldSide: Bool
    public let snippet: String?
    public var isResolved: Bool
    public let canReply: Bool
    public let canResolve: Bool
    public var comments: [Comment]
    /// The review it was left in. A review's own words carry its own id.
    var review: String?
    /// The code it's about, as it was then.
    var excerpt: [ExcerptLine] = []

    public init(
        id: String, path: String? = nil, line: Int? = nil, isOnOldSide: Bool = false, snippet: String? = nil,
        isResolved: Bool = false, canReply: Bool = false, canResolve: Bool = false, comments: [Comment]
    ) {
        self.id = id
        self.path = path
        self.line = line
        self.isOnOldSide = isOnOldSide
        self.snippet = snippet
        self.isResolved = isResolved
        self.canReply = canReply
        self.canResolve = canResolve
        self.comments = comments
    }
}

/// Someone, or a team, you can ask for a review.
public struct ReviewerChoice: Codable, Hashable, Identifiable, Sendable {
    /// GitHub's own id, which is what asking takes.
    public let id: String
    public let name: String
    public let detail: String
    public let isTeam: Bool
    public let avatar: URL?

    public init(id: String, name: String, detail: String = "", isTeam: Bool = false, avatar: URL? = nil) {
        self.id = id
        self.name = name
        self.detail = detail
        self.isTeam = isTeam
        self.avatar = avatar
    }

    var person: Person { Person(login: name, avatar: avatar) }
}

public enum ReviewVerdict: String, Sendable {
    case comment = "COMMENT", requestChanges = "REQUEST_CHANGES", approve = "APPROVE"

    var title: String {
        switch self {
        case .comment: "Comment"
        case .requestChanges: "Request changes"
        case .approve: "Approve"
        }
    }

    var done: String {
        switch self {
        case .comment: "Review sent"
        case .requestChanges: "Asked for changes"
        case .approve: "Approved"
        }
    }
}

public struct Reviewer: Hashable, Sendable {
    public enum Verdict: Sendable { case approved, changesRequested, waiting }

    public let person: Person
    public let verdict: Verdict
    public let id: String?

    public init(person: Person, verdict: Verdict, id: String? = nil) {
        self.id = id
        self.person = person
        self.verdict = verdict
    }
}

/// Everything the comments window shows about one PR.
public struct PullRequestDetails: Equatable, Sendable {
    public enum State: String, Sendable { case open = "OPEN", closed = "CLOSED", merged = "MERGED" }
    public enum Mergeable: String, Sendable { case yes = "MERGEABLE", conflicting = "CONFLICTING", unknown = "UNKNOWN" }

    public let id: String
    public let number: Int
    public let title: String
    public let body: String
    public let url: URL
    public var state: State
    public var isDraft: Bool
    public let createdAt: Date
    public let author: Person
    public let base: String
    public let head: String
    public let headCommit: String
    public let mergeable: Mergeable
    /// GitHub's word on whether the merge button would work.
    public let mergeState: String
    public let reviewDecision: ReviewDecision?
    public let checks: CheckState
    public let reviewers: [Reviewer]
    public var threads: [CommentThread]
    public let commits: [Commit]
    public let commitCount: Int
    /// By commit id, for the pictures in the history.
    public let commitAuthors: [String: Person]
    public let methods: [MergeMethod]
    public let canMerge: Bool
    /// Whether you may take it out of draft.
    public let canUpdate: Bool
    public let canAskReviewers: Bool
    public let additions: Int
    public let deletions: Int
    var images = ImageLinks()
    var reviews: [PullRequestReview] = []
    /// Nil when the fork it came from is gone.
    var headBranch: HeadBranch?

    public init(
        id: String, number: Int, title: String, body: String, url: URL, state: State = .open, isDraft: Bool = false,
        createdAt: Date, author: Person, base: String, head: String, headCommit: String,
        mergeable: Mergeable = .yes, mergeState: String = "CLEAN", reviewDecision: ReviewDecision? = nil,
        checks: CheckState = .passing, reviewers: [Reviewer] = [], threads: [CommentThread] = [], commits: [Commit] = [],
        commitCount: Int? = nil, commitAuthors: [String: Person] = [:], methods: [MergeMethod] = MergeMethod.allCases, canMerge: Bool = true,
        canUpdate: Bool = true, canAskReviewers: Bool = true, additions: Int = 0, deletions: Int = 0
    ) {
        self.additions = additions
        self.deletions = deletions
        self.id = id
        self.number = number
        self.title = title
        self.body = body
        self.url = url
        self.state = state
        self.isDraft = isDraft
        self.createdAt = createdAt
        self.author = author
        self.base = base
        self.head = head
        self.headCommit = headCommit
        self.mergeable = mergeable
        self.mergeState = mergeState
        self.reviewDecision = reviewDecision
        self.checks = checks
        self.reviewers = reviewers
        self.threads = threads
        self.commits = commits
        self.commitCount = commitCount ?? commits.count
        self.commitAuthors = commitAuthors
        self.methods = methods
        self.canMerge = canMerge
        self.canUpdate = canUpdate
        self.canAskReviewers = canAskReviewers
    }

    public var openThreads: [CommentThread] { threads.filter { !$0.isResolved } }
    public var resolvedThreads: [CommentThread] { threads.filter(\.isResolved) }
    /// What the header counts: conversations on code still open.
    public var unresolvedCount: Int { openThreads.filter { $0.path != nil }.count }

    public var readiness: Readiness { Readiness(self) }
}

/// Whether a PR can merge, and the one thing to know about it either way.
public struct Readiness: Equatable, Sendable {
    public let isReady: Bool
    public let title: String
    public let reason: String

    init(isReady: Bool, title: String, reason: String) {
        self.isReady = isReady
        self.title = title
        self.reason = reason
    }

    init(_ pr: PullRequestDetails) {
        func no(_ reason: String) -> Readiness { Readiness(isReady: false, title: "Not ready yet", reason: reason) }
        func names(_ verdict: Reviewer.Verdict) -> String {
            pr.reviewers.filter { $0.verdict == verdict }.map(\.person.login).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        }
        let approvers = names(.approved)
        switch pr.state {
        case .merged: self.init(isReady: false, title: "Merged", reason: "It’s on \(pr.base)"); return
        case .closed: self.init(isReady: false, title: "Closed", reason: "It was closed without merging"); return
        case .open: break
        }
        if pr.isDraft { self = no("It’s still a draft"); return }
        if pr.mergeable == .conflicting || pr.mergeState == "DIRTY" { self = no("It conflicts with \(pr.base)"); return }
        if pr.reviewDecision == .changesRequested {
            let who = names(.changesRequested)
            self = no(who.isEmpty ? "Changes were asked for" : "\(who) asked for changes")
            return
        }
        if pr.mergeable == .unknown || pr.mergeState == "UNKNOWN" { self = no("GitHub is still checking it"); return }
        if pr.mergeState == "BEHIND" { self = no("It needs the latest \(pr.base) first"); return }
        if pr.mergeState == "BLOCKED" {
            let waiting = names(.waiting)
            switch (pr.checks, pr.reviewDecision) {
            case (.failing, _): self = no("CI is failing")
            case (.running, _): self = no("CI is still running")
            case (_, .reviewRequired): self = no(waiting.isEmpty ? "It needs a review" : "Waiting on \(waiting)")
            default: self = no("A rule on \(pr.base) is blocking it")
            }
            return
        }
        if !pr.canMerge { self = no("You can’t merge in this repo"); return }
        let checks: String? = switch pr.checks {
        case .passing: "CI passing"
        case .running: "CI still running"
        case .failing: "CI failing"
        case .none: nil
        }
        let parts = [approvers.isEmpty ? nil : "\(approvers) approved", checks].compactMap { $0 }
        self.init(isReady: true, title: "Ready to merge", reason: parts.isEmpty ? "Nothing is in the way" : parts.joined(separator: ", "))
    }
}
