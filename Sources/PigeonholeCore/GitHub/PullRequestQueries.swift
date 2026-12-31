import Foundation
import PigeonholeDiff

extension Queries {
    static let pullRequest = """
    query($owner: String!, $repo: String!, $number: Int!) {
      repository(owner: $owner, name: $repo) {
        squashMergeAllowed mergeCommitAllowed rebaseMergeAllowed viewerPermission
        pullRequest(number: $number) {
          id number title body bodyHTML additions deletions url state isDraft createdAt headRefOid baseRefName headRefName
          mergeable mergeStateStatus reviewDecision viewerCanUpdate
          headRepository { id viewerPermission defaultBranchRef { name } }
          headRef { target { oid } refUpdateRule { allowsDeletions } }
          author { ...who }
          reviewRequests(first: 20) { nodes { requestedReviewer { 
            ... on User { ...who } ... on Bot { ...who } ... on Mannequin { ...who }
            ... on Team { id login: name teamAvatar: avatarUrl(size: 80) }
          } } }
          latestOpinionatedReviews(first: 20) { nodes { state author { ...who } } }
          comments(last: 100) { nodes { id body bodyHTML createdAt author { ...who } } }
          reviews(last: 100) { nodes { id body bodyHTML state createdAt author { ...who } } }
          reviewThreads(first: 100) { ...threads }
          commits(last: 100) { totalCount nodes { commit {
            oid abbreviatedOid messageHeadline messageBody committedDate
            author { name user { login avatarUrl(size: 80) } }
            statusCheckRollup { state }
          } } }
        }
      }
    }
    \(fragments)
    """

    static let moreThreads = """
    query($id: ID!, $after: String!) {
      node(id: $id) { ... on PullRequest { reviewThreads(first: 100, after: $after) { ...threads } } }
    }
    \(fragments)
    """

    private static let fragments = """
    fragment who on Actor { login avatarUrl(size: 80) ... on Node { id } }
    fragment threads on PullRequestReviewThreadConnection {
      pageInfo { hasNextPage endCursor }
      nodes {
        id isResolved path line originalLine originalStartLine diffSide viewerCanReply viewerCanResolve
        comments(first: 100) { nodes { id body bodyHTML diffHunk createdAt pullRequestReview { id } author { ...who } } }
      }
    }
    """

    static let reply = """
    mutation($id: ID!, $body: String!) {
      addPullRequestReviewThreadReply(input: {pullRequestReviewThreadId: $id, body: $body}) { clientMutationId }
    }
    """

    static let comment = """
    mutation($id: ID!, $body: String!) { addComment(input: {subjectId: $id, body: $body}) { clientMutationId } }
    """

    static let resolve = """
    mutation($id: ID!) { resolveReviewThread(input: {threadId: $id}) { clientMutationId } }
    """

    /// Teams only exist in an org, and only the ones you can see come back.
    static let reviewers = """
    query($owner: String!, $repo: String!, $people: String, $teams: String) {
      repository(owner: $owner, name: $repo) {
        assignableUsers(first: 100, after: $people) {
          pageInfo { hasNextPage endCursor }
          nodes { id login name avatarUrl(size: 80) }
        }
        owner { ... on Organization { teams(first: 100, after: $teams) {
          pageInfo { hasNextPage endCursor }
          nodes { id login: name teamAvatar: avatarUrl(size: 80) }
        } } }
      }
    }
    """

    /// `union` adds to who's been asked already, instead of replacing them.
    static let askReviewers = """
    mutation($id: ID!, $users: [ID!], $teams: [ID!]) {
      requestReviews(input: {pullRequestId: $id, userIds: $users, teamIds: $teams, union: true}) { clientMutationId }
    }
    """

    static let markReady = """
    mutation($id: ID!) { markPullRequestReadyForReview(input: {pullRequestId: $id}) { clientMutationId } }
    """

    static let review = """
    mutation($id: ID!, $event: PullRequestReviewEvent!, $body: String!, $commit: GitObjectID!) {
      addPullRequestReview(input: {pullRequestId: $id, event: $event, body: $body, commitOID: $commit}) { clientMutationId }
    }
    """

    /// The head commit goes along, so a push you haven't seen yet stops the
    /// merge instead of slipping in with it.
    static let merge = """
    mutation($id: ID!, $method: PullRequestMergeMethod!, $title: String, $head: GitObjectID!) {
      mergePullRequest(input: {pullRequestId: $id, mergeMethod: $method, commitHeadline: $title, expectedHeadOid: $head}) { clientMutationId }
    }
    """
}

extension Queries {
    /// One request for many files, each under its own name.
    static func contents(count: Int) -> String {
        let names = (0..<count).map { "f\($0)" }
        return """
        query($owner: String!, $repo: String!, \(names.map { "$\($0): String!" }.joined(separator: ", "))) {
          repository(owner: $owner, name: $repo) {
            \(names.map { "\($0): object(expression: $\($0)) { ... on Blob { text isTruncated } }" }.joined(separator: "\n    "))
          }
        }
        """
    }
}

extension GitHubAPI {
    public func fetchDetails(owner: String, repo: String, number: Int) async throws -> PullRequestDetails {
        let reply = try await send(Queries.pullRequest, variables: ["owner": owner, "repo": repo, "number": number])
        let data = try GraphQL.decode(DetailsData.self, from: reply)
        guard var details = data.details else {
            // Says so when an org wants single sign-on, for one.
            throw GitHubError.graphQL(Self.refusal(in: reply) ?? "GitHub couldn’t find that PR")
        }
        var next = data.nextThreads
        for _ in 1..<AppConfig.Search.maxThreadPages {
            guard let after = next else { break }
            let more: MoreThreads = try await post(Queries.moreThreads, variables: ["id": details.id, "after": after])
            details.threads += more.node?.reviewThreads.threads ?? []
            next = more.node?.reviewThreads.next
        }
        details.threads.sort { $0.comments[0].date < $1.comments[0].date }
        return details
    }

    private static func refusal(in data: Data) -> String? {
        struct Reply: Decodable { let errors: [GraphQL.Message]? }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.errors?.first?.message
    }

    public func reply(to thread: String, body: String) async throws {
        try await change(Queries.reply, ["id": thread, "body": body])
    }

    public func comment(on pullRequest: String, body: String) async throws {
        try await change(Queries.comment, ["id": pullRequest, "body": body])
    }

    public func resolve(thread: String) async throws { try await change(Queries.resolve, ["id": thread]) }

    public func merge(_ pullRequest: PullRequestDetails, method: MergeMethod, title: String?) async throws {
        var variables = ["id": pullRequest.id, "method": method.rawValue, "head": pullRequest.headCommit]
        variables["title"] = title
        try await change(Queries.merge, variables)
    }

    public func fetchReviewers(owner: String, repo: String) async throws -> [ReviewerChoice] {
        var (people, teams): ([ReviewerChoice], [ReviewerChoice]) = ([], [])
        var variables = ["owner": owner, "repo": repo]
        for _ in 0..<AppConfig.Search.maxReviewerPages {
            let reply = try await send(Queries.reviewers, variables: variables)
            guard let page = try GraphQL.decode(ReviewersData.self, from: reply).repository else {
                throw GitHubError.graphQL(Self.refusal(in: reply) ?? "GitHub couldn’t find that repo")
            }
            people += page.assignableUsers.choices(areTeams: false)
            teams += page.owner?.teams?.choices(areTeams: true) ?? []
            // Whichever list is done sits at its end while the other goes on.
            variables["people"] = page.assignableUsers.pageInfo.endCursor ?? variables["people"]
            variables["teams"] = page.owner?.teams?.pageInfo.endCursor ?? variables["teams"]
            guard page.assignableUsers.pageInfo.hasNextPage || page.owner?.teams?.pageInfo.hasNextPage == true else { break }
        }
        return teams + people
    }

    public func ask(_ reviewers: [ReviewerChoice], toReview pullRequest: String) async throws {
        try await change(Queries.askReviewers, [
            "id": pullRequest, "users": reviewers.filter { !$0.isTeam }.map(\.id), "teams": reviewers.filter(\.isTeam).map(\.id),
        ])
    }

    public func markReady(_ pullRequest: String) async throws { try await change(Queries.markReady, ["id": pullRequest]) }

    public func review(_ pullRequest: String, verdict: ReviewVerdict, body: String, commit: String) async throws {
        try await change(Queries.review, ["id": pullRequest, "event": verdict.rawValue, "body": body, "commit": commit])
    }

    /// Unlike a read, half an answer here means it didn't happen.
    func change(_ query: String, _ variables: [String: Any]) async throws {
        let data = try await send(query, variables: variables)
        if let message = Self.refusal(in: data) { throw GitHubError.graphQL(message) }
    }

    public func fetchDiff(owner: String, repo: String, number: Int) async throws -> [FileDiff] {
        try await diff(at: "repos/\(owner)/\(repo)/pulls/\(number)")
    }

    public func fetchDiff(owner: String, repo: String, commit: String) async throws -> [FileDiff] {
        try await diff(at: "repos/\(owner)/\(repo)/commits/\(commit)")
    }

    public func fetchContents(owner: String, repo: String, commit: String, paths: [String]) async throws -> [String: String] {
        let size = AppConfig.Search.filesPerPage
        let pages = stride(from: 0, to: paths.count, by: size).map { Array(paths[$0..<min($0 + size, paths.count)]) }
        var contents: [String: String] = [:]
        for page in pages {
            try Task.checkCancellation()
            var variables = ["owner": owner, "repo": repo]
            for (index, path) in page.enumerated() { variables["f\(index)"] = "\(commit):\(path)" }
            let reply: ContentsData = try await post(Queries.contents(count: page.count), variables: variables)
            for (index, path) in page.enumerated() {
                guard let blob = reply.repository?["f\(index)"] ?? nil, blob.isTruncated == false else { continue }
                contents[path] = blob.text
            }
        }
        return contents
    }

    private func diff(at path: String) async throws -> [FileDiff] {
        var request = URLRequest(url: endpoint.deletingLastPathComponent().appendingPathComponent(path))
        request.setValue("application/vnd.github.diff", forHTTPHeaderField: "Accept")
        return DiffParser.parse(try await load(request))
    }
}

private struct ContentsData: Decodable {
    struct Blob: Decodable {
        let text: String?
        let isTruncated: Bool?
    }

    let repository: [String: Blob?]?
}

struct DetailsData: Decodable {
    struct Who: Decodable {
        let id: String?
        let login: String?
        let avatarUrl: URL?
        let teamAvatar: URL?

        var person: Person { login.map { Person(login: $0, avatar: avatarUrl ?? teamAvatar) } ?? .ghost }
    }

    struct Request: Decodable { let requestedReviewer: Who? }

    struct Review: Decodable {
        let state: String
        let author: Who?
    }

    struct Note: Decodable {
        let id: String
        let body: String
        let bodyHTML: String?
        let createdAt: Date
        let author: Who?
        let diffHunk: String?
        let state: String?
        let pullRequestReview: Owner?

        struct Owner: Decodable { let id: String }

        var comment: Comment { Comment(id: id, author: author?.person ?? .ghost, body: body, date: createdAt, images: ImageLinks(body, html: bodyHTML ?? "")) }
    }

    struct Thread: Decodable {
        let id: String
        let isResolved: Bool
        let path: String
        let line: Int?
        let originalLine: Int?
        let originalStartLine: Int?
        let diffSide: String
        let viewerCanReply: Bool
        let viewerCanResolve: Bool
        let comments: Nodes<Note>

        var thread: CommentThread {
            // The commented line is the last one of the hunk.
            let last = comments.items.first?.diffHunk?.split(separator: "\n").last
            var thread = CommentThread(
                id: id, path: path, line: line, isOnOldSide: diffSide == "LEFT",
                snippet: last.map { $0.dropFirst().trimmingCharacters(in: .whitespaces) },
                isResolved: isResolved, canReply: viewerCanReply, canResolve: viewerCanResolve,
                comments: comments.items.map(\.comment)
            )
            thread.review = comments.items.first?.pullRequestReview?.id
            let hunk = comments.items.first?.diffHunk ?? ""
            if let start = originalStartLine, let end = originalLine, start < end {
                thread.excerpt = ExcerptLine.excerpt(of: hunk, count: end - start + 1)
            } else {
                thread.excerpt = ExcerptLine.excerpt(of: hunk)
            }
            return thread
        }
    }

    struct Threads: Decodable {
        let pageInfo: RepoPage.PageInfo?
        let nodes: [Lossy<Thread>]

        var threads: [CommentThread] { nodes.compactMap(\.value?.thread).filter { !$0.comments.isEmpty } }
        var next: String? { pageInfo?.hasNextPage == true ? pageInfo?.endCursor : nil }
    }

    struct CommitNode: Decodable {
        struct Body: Decodable {
            struct Author: Decodable {
                let name: String?
                let user: Who?
            }

            let oid: String
            let abbreviatedOid: String
            let messageHeadline: String
            let messageBody: String?
            let committedDate: Date
            let author: Author?
            let statusCheckRollup: PRNode.CommitNode.Commit.Rollup?
        }

        let commit: Body
    }

    struct Commits: Decodable {
        let totalCount: Int
        let nodes: [Lossy<CommitNode>]
    }

    struct Node: Decodable {
        let id: String
        let number: Int
        let title: String
        let body: String
        let bodyHTML: String?
        let additions: Int?
        let deletions: Int?
        let url: URL
        let state: String
        let isDraft: Bool
        let createdAt: Date
        let headRefOid: String
        let baseRefName: String
        let headRefName: String
        let mergeable: String
        let mergeStateStatus: String
        let reviewDecision: String?
        let viewerCanUpdate: Bool?
        let headRepository: HeadBranch.Repository?
        let headRef: HeadBranch.Ref?
        let author: Who?
        let reviewRequests: Nodes<Request>
        let latestOpinionatedReviews: Nodes<Review>
        let comments: Nodes<Note>
        let reviews: Nodes<Note>
        let reviewThreads: Threads
        let commits: Commits
    }

    struct Repository: Decodable {
        let squashMergeAllowed: Bool
        let mergeCommitAllowed: Bool
        let rebaseMergeAllowed: Bool
        let viewerPermission: String?
        let pullRequest: Node?
    }

    let repository: Repository?

    var nextThreads: String? { repository?.pullRequest?.reviewThreads.next }

    var details: PullRequestDetails? {
        guard let repository, let node = repository.pullRequest else { return nil }
        let commits = node.commits.nodes.compactMap(\.value?.commit)
        let asked = node.reviewRequests.items.compactMap(\.requestedReviewer).filter { $0.login != nil }
        let reviewed = node.latestOpinionatedReviews.items.compactMap { review -> Reviewer? in
            let person = review.author?.person ?? .ghost
            // Asked again since, so the old verdict no longer stands.
            guard !asked.contains(where: { $0.person == person }) else { return nil }
            switch review.state {
            case "APPROVED": return Reviewer(person: person, verdict: .approved, id: review.author?.id)
            case "CHANGES_REQUESTED": return Reviewer(person: person, verdict: .changesRequested, id: review.author?.id)
            default: return nil
            }
        }
        // A review's own message isn't a thread, but reads like a comment.
        // One you haven't submitted yet isn't for anyone to see.
        let notes = (node.comments.items + node.reviews.items.filter { !$0.body.isEmpty && $0.state != "PENDING" })
            .map { CommentThread(id: $0.id, comments: [$0.comment]) }
        let threads = (notes + node.reviewThreads.threads)
            .sorted { $0.comments[0].date < $1.comments[0].date }
        let methods: [MergeMethod] = [
            repository.squashMergeAllowed ? .squash : nil, repository.mergeCommitAllowed ? .merge : nil,
            repository.rebaseMergeAllowed ? .rebase : nil,
        ].compactMap { $0 }
        var details = PullRequestDetails(
            id: node.id, number: node.number, title: node.title, body: node.body, url: node.url,
            state: PullRequestDetails.State(rawValue: node.state) ?? .open, isDraft: node.isDraft, createdAt: node.createdAt,
            author: node.author?.person ?? .ghost, base: node.baseRefName, head: node.headRefName, headCommit: node.headRefOid,
            mergeable: PullRequestDetails.Mergeable(rawValue: node.mergeable) ?? .unknown, mergeState: node.mergeStateStatus,
            reviewDecision: node.reviewDecision.flatMap(ReviewDecision.init(rawValue:)),
            checks: CheckState(rollup: commits.last?.statusCheckRollup?.state),
            reviewers: reviewed + asked.map { Reviewer(person: $0.person, verdict: .waiting, id: $0.id) },
            threads: threads,
            commits: commits.reversed().map {
                Commit(id: $0.oid, shortID: $0.abbreviatedOid, subject: $0.messageHeadline, body: $0.messageBody ?? "",
                       author: $0.author?.user?.login ?? $0.author?.name ?? "ghost",
                       email: "", date: $0.committedDate, isPushed: true, isOwn: true)
            },
            commitCount: node.commits.totalCount,
            commitAuthors: Dictionary(commits.compactMap { commit in commit.author?.user.map { (commit.oid, $0.person) } }, uniquingKeysWith: { $1 }),
            methods: methods,
            canMerge: ["ADMIN", "MAINTAIN", "WRITE"].contains(repository.viewerPermission ?? ""),
            canUpdate: node.viewerCanUpdate ?? false,
            canAskReviewers: ["ADMIN", "MAINTAIN", "WRITE", "TRIAGE"].contains(repository.viewerPermission ?? ""),
            additions: node.additions ?? 0, deletions: node.deletions ?? 0
        )
        details.headBranch = node.headRepository.map { HeadBranch($0, name: node.headRefName, commit: node.headRefOid, ref: node.headRef) }
        details.images = ImageLinks(node.body, html: node.bodyHTML ?? "")
        details.reviews = node.reviews.items.filter { $0.state != "PENDING" }.map {
            PullRequestReview(id: $0.id, author: $0.author?.person ?? .ghost, date: $0.createdAt, verdict: $0.state.flatMap(PullRequestReview.Verdict.init(rawValue:)) ?? .commented)
        }
        return details
    }
}

struct ReviewersData: Decodable {
    struct Entry: Decodable {
        let id: String
        let login: String
        let name: String?
        let avatarUrl: URL?
        let teamAvatar: URL?
    }

    struct Page: Decodable {
        let pageInfo: RepoPage.PageInfo
        let nodes: [Lossy<Entry>]

        func choices(areTeams: Bool) -> [ReviewerChoice] {
            nodes.compactMap(\.value).map {
                ReviewerChoice(id: $0.id, name: $0.login, detail: areTeams ? "Team" : $0.name ?? "", isTeam: areTeams, avatar: $0.avatarUrl ?? $0.teamAvatar)
            }
        }
    }

    struct Owner: Decodable { let teams: Page? }

    struct Repository: Decodable {
        let assignableUsers: Page
        let owner: Owner?
    }

    let repository: Repository?
}

struct MoreThreads: Decodable {
    struct Node: Decodable { let reviewThreads: DetailsData.Threads }

    let node: Node?
}
