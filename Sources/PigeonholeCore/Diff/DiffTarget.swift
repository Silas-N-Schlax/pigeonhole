import Foundation
import PigeonholeDiff

/// What one diff window is about: one branch, in one place.
public struct DiffTarget: Identifiable, Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// Checked out in this folder, so everything works.
        case checkout(URL)
        /// Only a branch in this clone. You can read it but not commit to it.
        case branch(in: URL)
        /// Not on this Mac. Read from GitHub.
        case gitHub
    }

    public let owner: String
    public let repo: String
    public let branch: String
    public let source: Source
    public let pullRequest: PullRequest?
    public let isDefaultBranch: Bool

    public init(
        owner: String, repo: String, branch: String, source: Source,
        pullRequest: PullRequest? = nil, isDefaultBranch: Bool = false
    ) {
        self.owner = owner
        self.repo = repo
        self.branch = branch
        self.source = source
        self.pullRequest = pullRequest
        self.isDefaultBranch = isDefaultBranch
    }

    public init(_ checkout: Checkout, pullRequest: PullRequest? = nil) {
        self.init(
            owner: checkout.owner, repo: checkout.repo, branch: checkout.branch, source: .checkout(checkout.directory),
            pullRequest: pullRequest, isDefaultBranch: checkout.isDefaultBranch
        )
    }

    /// A folder keeps its window whatever branch it's on.
    public var id: String {
        switch source {
        case .checkout(let folder): folder.path
        case .branch(let folder): "\(folder.path)#\(branch)"
        case .gitHub: pullRequest?.id ?? key
        }
    }

    public var key: String { Branch.key(owner: owner, repo: repo, name: branch) }
    /// A clone with no GitHub remote has no owner to show.
    public var repoLabel: String { owner.isEmpty ? repo : "\(owner)/\(repo)" }
    public var isEditable: Bool { if case .checkout = source { true } else { false } }

    public var folder: URL? {
        switch source {
        case .checkout(let folder), .branch(let folder): folder
        case .gitHub: nil
        }
    }
}

/// Somewhere ⌘K can take you.
public struct Place: Identifiable, Equatable, Sendable {
    public let title: String
    public let target: DiffTarget
    public let changedFiles: Int

    public var id: String { target.id }

    var ticketKey: String? { TicketKey.of(title: title, branch: target.branch) }

    /// Tells apart places on one card, which often share a name: the
    /// folder it's in on this Mac, or else the repo, and its PR.
    var whereabouts: String {
        let place = if case .checkout(let folder) = target.source { folder.lastPathComponent } else { target.repo }
        return target.pullRequest.map { "\(place) #\($0.number)" } ?? place
    }
}
