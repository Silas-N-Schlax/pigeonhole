import Foundation

extension Queries {
    static let openPullRequests = """
    query($owner: String!, $repo: String!, $after: String) {
      repository(owner: $owner, name: $repo) {
        defaultBranchRef { name }
        pullRequests(states: OPEN, first: 100, after: $after, orderBy: {field: UPDATED_AT, direction: DESC}) {
          pageInfo { hasNextPage endCursor }
          nodes { number headRefName baseRefName isCrossRepository stack { number } }
        }
      }
    }
    """

    static let stackEntries = """
    query($owner: String!, $repo: String!, $number: Int!) {
      repository(owner: $owner, name: $repo) { pullRequest(number: $number) {
        stack { number baseRefName entries(first: 100) { nodes { position pullRequest { number } } } }
      } }
    }
    """

    /// Each PR gets a name of its own, so one trip brings all of them.
    static func layers(_ numbers: [Int]) -> String {
        """
        query($owner: String!, $repo: String!) {
          repository(owner: $owner, name: $repo) { \(numbers.map { "p\($0): pullRequest(number: \($0)) { ...layer }" }.joined(separator: " ")) }
        }
        fragment layer on PullRequest {
          id number title url state isDraft updatedAt headRefName baseRefName headRefOid mergeable mergeStateStatus reviewDecision
          author { login }
          reviewThreads(first: 100) { nodes { isResolved } }
          commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
        }
        """
    }
}

/// Reading is GraphQL. Changing a stack, or merging one, is only in REST.
extension GitHubAPI {
    public func fetchStack(owner: String, repo: String, number: Int) async throws -> PullRequestStack? {
        async let open = openLinks(owner: owner, repo: repo)
        let own = try await entries(owner: owner, repo: repo, number: number)
        let chain = StackLink.chain(through: number, in: try await open)
        var (stack, loose) = (own, [Int]())
        if let own {
            // What's been built on top since, unless it's a stack itself.
            let top = chain.lastIndex { $0.stack == own.number } ?? chain.count - 1
            loose = chain.dropFirst(top + 1).prefix { $0.stack == nil }.map(\.number)
        } else if let index = chain.firstIndex(where: { $0.number == number }) {
            let start = chain[..<index].lastIndex { $0.stack != nil }
            loose = chain[((start ?? -1) + 1)...].prefix { $0.stack == nil }.map(\.number)
            // Only the top of a stack can take another on.
            if let start, let below = try await entries(owner: owner, repo: repo, number: chain[start].number),
               below.numbers.last == chain[start].number { stack = below }
        }
        let numbers = (stack?.numbers ?? []) + loose
        guard stack != nil || numbers.count > 1 else { return nil }
        let reply: LayersData = try await post(Queries.layers(numbers), variables: ["owner": owner, "repo": repo])
        let layers = numbers.compactMap { number in
            reply.repository?["p\(number)"]?.value?.layer(isStacked: stack?.numbers.contains(number) == true)
        }
        guard let bottom = layers.first else { return nil }
        return PullRequestStack(number: stack?.number, base: stack?.base ?? bottom.base, layers: layers)
    }

    private func openLinks(owner: String, repo: String) async throws -> [StackLink] {
        var (links, variables) = ([StackLink](), ["owner": owner, "repo": repo])
        for _ in 0..<AppConfig.Search.maxStackPages {
            let data: OpenData = try await post(Queries.openPullRequests, variables: variables)
            guard let repository = data.repository else { break }
            let page = repository.pullRequests
            // A release PR from main isn't what every other PR builds on.
            links += page.nodes.compactMap(\.value).filter { !$0.isCrossRepository && $0.headRefName != repository.defaultBranchRef?.name }.map {
                StackLink(number: $0.number, head: $0.headRefName, base: $0.baseRefName, stack: $0.stack?.number)
            }
            guard page.pageInfo.hasNextPage, let after = page.pageInfo.endCursor else { break }
            variables["after"] = after
        }
        return links
    }

    private func entries(owner: String, repo: String, number: Int) async throws -> (number: Int, base: String, numbers: [Int])? {
        let data: EntriesData = try await post(Queries.stackEntries, variables: ["owner": owner, "repo": repo, "number": number])
        guard let stack = data.repository?.pullRequest?.stack else { return nil }
        return (stack.number, stack.baseRefName, stack.entries.items.sorted { $0.position < $1.position }.map(\.pullRequest.number))
    }

    public func makeStack(owner: String, repo: String, of numbers: [Int]) async throws {
        _ = try await rest("POST", "repos/\(owner)/\(repo)/stacks", ["pull_requests": numbers])
    }

    public func add(_ numbers: [Int], toStack stack: Int, owner: String, repo: String) async throws {
        _ = try await rest("POST", "repos/\(owner)/\(repo)/stacks/\(stack)/add", ["pull_requests": numbers])
    }

    public func unstack(_ stack: Int, owner: String, repo: String) async throws {
        _ = try await rest("POST", "repos/\(owner)/\(repo)/stacks/\(stack)/unstack")
    }

    /// Merges `layer` and everything under it, or none of it. GitHub does
    /// this in its own time, so this waits for the answer. The commit goes
    /// along, so a push nobody has seen stops it.
    public func mergeStack(upTo layer: StackLayer, method: MergeMethod, owner: String, repo: String) async throws -> StackMergeOutcome {
        let path = "repos/\(owner)/\(repo)/pulls/\(layer.number)/merge-async"
        var reply = try JSONDecoder().decode(MergeReply.self, from: try await rest(
            "PUT", path, ["sha": layer.headCommit, "merge_method": method.rawValue.lowercased()]
        ))
        let id = reply.details.uuid
        var misses = 0
        for _ in 0..<AppConfig.Diff.stackMergeTries {
            switch reply.status {
            case "merged": return .merged
            case "enqueued": return .queued
            case "failed": throw GitHubError.graphQL(reply.details.message ?? "GitHub couldn’t merge it")
            default: break
            }
            guard let id else { break }
            try await Task.sleep(for: .seconds(AppConfig.Diff.stackMergeDelay))
            do {
                reply = try JSONDecoder().decode(MergeReply.self, from: try await rest("GET", "\(path)/\(id)"))
                misses = 0
            } catch where misses < 5 && !(error is CancellationError) {
                // The merge goes on without us, so a dropped call isn't the end.
                misses += 1
            }
        }
        throw GitHubError.graphQL("GitHub is still merging. Check back in a minute.")
    }

    private func rest(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> Data {
        var request = URLRequest(url: endpoint.deletingLastPathComponent().appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        // An answer from the cache would say "pending" for good.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, status) = try await answer(to: request)
        if status == 409, path.hasSuffix("merge-async") { throw GitHubError.graphQL("GitHub is already merging this") }
        guard (200..<300).contains(status) else {
            throw Refusal.message(in: data).map(GitHubError.graphQL) ?? GitHubError.http(status)
        }
        return data
    }
}

/// Why REST said no. The useful part can be in any of three places.
enum Refusal {
    static func message(in data: Data) -> String? {
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let errors = reply["errors"] as? [Any] ?? []
        let first = errors.lazy.compactMap { $0 as? String ?? ($0 as? [String: Any])?["message"] as? String }.first
        return first ?? (reply["details"] as? [String: Any])?["message"] as? String ?? reply["message"] as? String
    }
}

struct MergeReply: Decodable {
    struct Details: Decodable {
        let message: String?
        let uuid: String?
    }

    let status: String
    let details: Details
}

private struct OpenData: Decodable {
    struct Stack: Decodable { let number: Int }

    struct Node: Decodable {
        let number: Int
        let headRefName: String
        let baseRefName: String
        let isCrossRepository: Bool
        let stack: Stack?
    }

    struct Page: Decodable {
        let pageInfo: RepoPage.PageInfo
        let nodes: [Lossy<Node>]
    }

    struct Ref: Decodable { let name: String }

    struct Repository: Decodable {
        let defaultBranchRef: Ref?
        let pullRequests: Page
    }

    let repository: Repository?
}

private struct EntriesData: Decodable {
    struct Number: Decodable { let number: Int }

    struct Entry: Decodable {
        let position: Int
        let pullRequest: Number
    }

    struct Stack: Decodable {
        let number: Int
        let baseRefName: String
        let entries: Nodes<Entry>
    }

    struct Node: Decodable { let stack: Stack? }
    struct Repository: Decodable { let pullRequest: Node? }

    let repository: Repository?
}

struct LayersData: Decodable {
    struct Node: Decodable {
        let id: String
        let number: Int
        let title: String
        let url: URL
        let state: String
        let isDraft: Bool
        let updatedAt: Date
        let headRefName: String
        let baseRefName: String
        let headRefOid: String
        let mergeable: String
        let mergeStateStatus: String
        let reviewDecision: String?
        let author: Login?
        let reviewThreads: Nodes<PRNode.Thread>
        let commits: Nodes<PRNode.CommitNode>

        func layer(isStacked: Bool) -> StackLayer {
            StackLayer(
                id: id, number: number, title: title, url: url, author: author?.login ?? "ghost", branch: headRefName, base: baseRefName,
                headCommit: headRefOid, updatedAt: updatedAt, state: PullRequestDetails.State(rawValue: state) ?? .open, isDraft: isDraft,
                mergeable: PullRequestDetails.Mergeable(rawValue: mergeable) ?? .unknown, mergeState: mergeStateStatus,
                reviewDecision: reviewDecision.flatMap(ReviewDecision.init(rawValue:)),
                checks: CheckState(rollup: commits.items.last?.commit.statusCheckRollup?.state),
                unresolved: reviewThreads.items.filter { !$0.isResolved }.count, isStacked: isStacked
            )
        }
    }

    let repository: [String: Lossy<Node>]?
}
