import Foundation

extension Queries {
    /// One lookup per branch, `b0` on up. By name, not by search, since a
    /// search only reaches your newest closed PRs.
    static func pastHeads(count: Int) -> String {
        let indexes = 0..<count
        let variables = indexes.map { "$owner\($0): String!, $repo\($0): String!, $name\($0): String!" }.joined(separator: ", ")
        let lookups = indexes.map { index in
            """
            b\(index): repository(owner: $owner\(index), name: $repo\(index)) {
              \(pastPulls(named: "$name\(index)"))
              parent { \(pastPulls(named: "$name\(index)")) }
            }
            """
        }.joined(separator: "\n")
        return """
        query(\(variables)) {
        \(lookups)
        }
        fragment heads on PullRequestConnection {
          nodes {
            headRefName author { login } isCrossRepository
            headRepository { name owner { login } } repository { name owner { login } }
          }
        }
        """
    }

    private static func pastPulls(named name: String) -> String {
        "pullRequests(headRefName: \(name), first: \(AppConfig.Search.pastPullsPerBranch), "
            + "orderBy: {field: CREATED_AT, direction: DESC}) { ...heads }"
    }
}

struct PastHeadsData: Decodable {
    struct Repository: Decodable {
        struct Parent: Decodable {
            let pullRequests: Nodes<Pull>
        }

        let pullRequests: Nodes<Pull>
        /// A fork's PRs are listed on the repo it came from.
        let parent: Parent?
    }

    struct Pull: Decodable {
        let author: Login?
        let head: HeadNode

        private enum CodingKeys: String, CodingKey { case author }

        init(from decoder: Decoder) throws {
            author = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Login.self, forKey: .author)
            head = try HeadNode(from: decoder)
        }
    }

    let repositories: [Repository]

    /// A repo the token can't see comes back null.
    init(from decoder: Decoder) throws {
        let found = try decoder.singleValueContainer().decode([String: Lossy<Repository>].self)
        repositories = found.values.compactMap(\.value)
    }

    /// Someone else's fork can use the same branch name, so only yours count.
    func keys(by viewer: String) -> Set<String> {
        let pulls = repositories.flatMap { $0.pullRequests.items + ($0.parent?.pullRequests.items ?? []) }
        return Set(pulls.filter { $0.author?.login.caseInsensitiveCompare(viewer) == .orderedSame }.flatMap(\.head.keys))
    }
}
