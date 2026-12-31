import Foundation
import PigeonholeDiff

/// Every call the app makes to GitHub. The board only reads; the ones that
/// write happen when you press their button in a diff window.
/// `GitHubAPI` talks to api.github.com; the checks use a fake.
public protocol GitHubClient: Sendable {
    func fetchBoard() async throws -> Board
    /// `Branch.key`s of the ones that ever had a PR by `viewer`, however old.
    func fetchPastHeads(of branches: [Branch], viewer: String) async throws -> Set<String>
    func fetchRepos() async throws -> RepoCatalog
    /// Logins of the organizations you belong to.
    func fetchOrganizations() async throws -> [String]
    func fetchDetails(owner: String, repo: String, number: Int) async throws -> PullRequestDetails
    func fetchDiff(owner: String, repo: String, number: Int) async throws -> [FileDiff]
    func fetchDiff(owner: String, repo: String, commit: String) async throws -> [FileDiff]
    /// Files as of a commit, by path, leaving out any that aren't text.
    func fetchContents(owner: String, repo: String, commit: String, paths: [String]) async throws -> [String: String]

    func reply(to thread: String, body: String) async throws
    func comment(on pullRequest: String, body: String) async throws
    func resolve(thread: String) async throws
    func merge(_ pullRequest: PullRequestDetails, method: MergeMethod, title: String?) async throws
    /// Refuses when another open PR still needs the branch.
    func delete(_ branch: HeadBranch) async throws
    func restore(_ branch: HeadBranch) async throws

    /// Everyone who could review in this repo, teams first.
    func fetchReviewers(owner: String, repo: String) async throws -> [ReviewerChoice]
    func ask(_ reviewers: [ReviewerChoice], toReview pullRequest: String) async throws
    func markReady(_ pullRequest: String) async throws
    /// `commit` is the one that was read, which may no longer be the newest.
    func review(_ pullRequest: String, verdict: ReviewVerdict, body: String, commit: String) async throws

    /// The stack a PR is in, or the PRs it could make one with.
    func fetchStack(owner: String, repo: String, number: Int) async throws -> PullRequestStack?
    /// Bottom first.
    func makeStack(owner: String, repo: String, of numbers: [Int]) async throws
    func add(_ numbers: [Int], toStack stack: Int, owner: String, repo: String) async throws
    func unstack(_ stack: Int, owner: String, repo: String) async throws
    func mergeStack(upTo layer: StackLayer, method: MergeMethod, owner: String, repo: String) async throws -> StackMergeOutcome
}

/// So a fake only has to answer what its check asks for.
public extension GitHubClient {
    func fetchOrganizations() async throws -> [String] { [] }
    func fetchPastHeads(of branches: [Branch], viewer: String) async throws -> Set<String> { [] }
    func fetchDetails(owner: String, repo: String, number: Int) async throws -> PullRequestDetails { throw GitHubError.http(404) }
    func fetchDiff(owner: String, repo: String, number: Int) async throws -> [FileDiff] { throw GitHubError.http(404) }
    func fetchDiff(owner: String, repo: String, commit: String) async throws -> [FileDiff] { throw GitHubError.http(404) }
    func fetchContents(owner: String, repo: String, commit: String, paths: [String]) async throws -> [String: String] { [:] }
    func reply(to thread: String, body: String) async throws { throw GitHubError.http(404) }
    func comment(on pullRequest: String, body: String) async throws { throw GitHubError.http(404) }
    func resolve(thread: String) async throws { throw GitHubError.http(404) }
    func merge(_ pullRequest: PullRequestDetails, method: MergeMethod, title: String?) async throws { throw GitHubError.http(404) }
    func delete(_ branch: HeadBranch) async throws { throw GitHubError.http(404) }
    func restore(_ branch: HeadBranch) async throws { throw GitHubError.http(404) }
    func fetchReviewers(owner: String, repo: String) async throws -> [ReviewerChoice] { throw GitHubError.http(404) }
    func ask(_ reviewers: [ReviewerChoice], toReview pullRequest: String) async throws { throw GitHubError.http(404) }
    func markReady(_ pullRequest: String) async throws { throw GitHubError.http(404) }
    func review(_ pullRequest: String, verdict: ReviewVerdict, body: String, commit: String) async throws { throw GitHubError.http(404) }
    func fetchStack(owner: String, repo: String, number: Int) async throws -> PullRequestStack? { nil }
    func makeStack(owner: String, repo: String, of numbers: [Int]) async throws { throw GitHubError.http(404) }
    func add(_ numbers: [Int], toStack stack: Int, owner: String, repo: String) async throws { throw GitHubError.http(404) }
    func unstack(_ stack: Int, owner: String, repo: String) async throws { throw GitHubError.http(404) }
    func mergeStack(upTo layer: StackLayer, method: MergeMethod, owner: String, repo: String) async throws -> StackMergeOutcome {
        throw GitHubError.http(404)
    }
}

public enum GitHubError: Error, Equatable {
    case unauthorized
    case http(Int)
    case graphQL(String)
}

public enum GitHubCLIError: Error, Equatable {
    case notInstalled
    case notLoggedIn
}

/// Borrows the GitHub CLI's login rather than asking for a token of our own:
/// one login already covers every org you've authorized it for, and the app
/// keeps nothing in the Keychain, so rebuilds never prompt.
public enum GitHubCLI {
    /// GUI apps don't inherit your shell's PATH, so look where Homebrew and
    /// the installer put it.
    static let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]

    public static func token() async throws -> String {
        try await Task.detached { try readToken() }.value
    }

    static func readToken() throws -> String {
        let environment = ProcessInfo.processInfo.environment
        for key in ["GH_TOKEN", "GITHUB_TOKEN"] {
            if let token = environment[key], !token.isEmpty { return token }
        }
        guard let path = candidates.first(where: FileManager.default.isExecutableFile) else {
            throw GitHubCLIError.notInstalled
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["auth", "token"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let token = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, !token.isEmpty else {
            throw GitHubCLIError.notLoggedIn
        }
        return token
    }
}

public struct GitHubAPI: GitHubClient {
    let token: String
    let session: URLSession
    let endpoint: URL

    public init(
        token: String,
        session: URLSession = .shared,
        endpoint: URL = URL(string: "https://api.github.com/graphql")!
    ) {
        self.token = token
        self.session = session
        self.endpoint = endpoint
    }

    public func fetchBoard() async throws -> Board {
        let data: BoardData = try await post(Queries.board, variables: [
            "mine": AppConfig.Search.mine,
            "review": AppConfig.Search.reviews,
            "closed": AppConfig.Search.closed,
        ])
        return data.board
    }

    public func fetchPastHeads(of branches: [Branch], viewer: String) async throws -> Set<String> {
        var heads: Set<String> = []
        for start in stride(from: 0, to: branches.count, by: AppConfig.Search.pastBranchesPerPage) {
            let page = branches[start...].prefix(AppConfig.Search.pastBranchesPerPage)
            var variables: [String: Any] = [:]
            for (index, branch) in page.enumerated() {
                variables["owner\(index)"] = branch.owner
                variables["repo\(index)"] = branch.repo
                variables["name\(index)"] = branch.name
            }
            let data: PastHeadsData = try await post(Queries.pastHeads(count: page.count), variables: variables)
            heads.formUnion(data.keys(by: viewer))
        }
        return heads
    }

    public func fetchOrganizations() async throws -> [String] {
        let data: OrganizationsData = try await post(Queries.organizations, variables: [:])
        return data.logins
    }

    /// Yours first, then each org's, then repos you've only contributed to.
    public func fetchRepos() async throws -> RepoCatalog {
        let first: ReposData = try await post(Queries.repos, variables: [:])
        var own = first.viewer.repositories.repos
        var after = first.viewer.repositories.next
        for _ in 1..<AppConfig.Search.maxRepoPages {
            guard let cursor = after else { break }
            let page: ReposData = try await post(Queries.repos, variables: ["after": cursor])
            own += page.viewer.repositories.repos
            after = page.viewer.repositories.next
        }
        let orgs = first.viewer.organizations.items.map(\.login)
        let orgRepos = await withTaskGroup(of: (Int, [String]).self) { group in
            for (index, org) in orgs.enumerated() {
                group.addTask { (index, await repos(inOrg: org)) }
            }
            var found = [[String]](repeating: [], count: orgs.count)
            for await (index, repos) in group { found[index] = repos }
            return found.flatMap { $0 }
        }
        return RepoCatalog(repos: own + orgRepos + first.viewer.repositoriesContributedTo.repos)
    }

    /// An org that hasn't authorized the token for SSO errors out on its
    /// own, so it drops from the list rather than failing the rest.
    private func repos(inOrg login: String) async -> [String] {
        var repos: [String] = []
        var after: String?
        for _ in 0..<AppConfig.Search.maxRepoPages {
            var variables = ["login": login]
            variables["after"] = after
            guard let data: OrgReposData = try? await post(Queries.orgRepos, variables: variables),
                  let page = data.organization?.repositories else { break }
            repos += page.repos
            after = page.next
            if after == nil { break }
        }
        return repos
    }

    func post<T: Decodable>(_ query: String, variables: [String: Any]) async throws -> T {
        try GraphQL.decode(T.self, from: try await send(query, variables: variables))
    }

    func send(_ query: String, variables: [String: Any]) async throws -> Data {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "query": query,
            "variables": variables,
        ] as [String: Any])
        return try await load(request)
    }

    func load(_ request: URLRequest) async throws -> Data {
        let (data, status) = try await answer(to: request)
        guard (200..<300).contains(status) else { throw GitHubError.http(status) }
        return data
    }

    func answer(to request: URLRequest) async throws -> (data: Data, status: Int) {
        var request = request
        request.setValue("bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("Pigeonhole", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw GitHubError.unauthorized }
        return (data, status)
    }
}
