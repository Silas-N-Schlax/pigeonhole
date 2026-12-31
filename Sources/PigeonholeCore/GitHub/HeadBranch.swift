import Foundation

/// The branch a PR came from, which may be gone from GitHub.
public struct HeadBranch: Equatable, Sendable {
    public enum Action: Sendable { case delete, restore }

    /// GitHub's id for the repo it's in, which is a fork's for some PRs.
    let repository: String
    let name: String
    /// Where the PR left it, and where restoring puts it back.
    let commit: String
    /// Where it is now. Nil once it's deleted.
    var tip: String?
    let canChange: Bool

    /// Commits newer than the PR's would be lost, so those keep the branch.
    var action: Action? {
        guard canChange else { return nil }
        guard let tip else { return .restore }
        return tip == commit ? .delete : nil
    }
}

extension HeadBranch {
    struct Repository: Decodable {
        struct Default: Decodable { let name: String }

        let id: String
        let viewerPermission: String?
        let defaultBranchRef: Default?
    }

    struct Ref: Decodable {
        struct Target: Decodable { let oid: String }
        struct Rule: Decodable { let allowsDeletions: Bool? }

        let target: Target?
        let refUpdateRule: Rule?
    }

    init(_ repository: Repository, name: String, commit: String, ref: Ref?) {
        self.init(
            repository: repository.id, name: name, commit: commit, tip: ref.map { $0.target?.oid ?? "" },
            canChange: ["ADMIN", "MAINTAIN", "WRITE"].contains(repository.viewerPermission ?? "")
                && name != repository.defaultBranchRef?.name && ref?.refUpdateRule?.allowsDeletions != false
        )
    }
}

/// Who else needs a branch, asked right before deleting it.
struct BranchUse: Decodable {
    struct Number: Decodable { let number: Int }

    struct Ref: Decodable {
        let id: String
        let target: HeadBranch.Ref.Target?
        let associatedPullRequests: Nodes<Number>
    }

    let ref: Ref?
    let pullRequests: Nodes<Number>

    /// GitHub closes any open PR whose branch or base goes away.
    func blocker(for branch: HeadBranch) -> String? {
        if let above = pullRequests.items.first { return "#\(above.number) is still open on top of \(branch.name)" }
        if let same = ref?.associatedPullRequests.items.first { return "#\(same.number) is still open from \(branch.name)" }
        if let ref, ref.target?.oid != branch.commit { return "\(branch.name) has newer commits that aren’t in this PR" }
        return nil
    }
}

private struct BranchUseData: Decodable { let node: BranchUse? }

extension Queries {
    static let branchUse = """
    query($repo: ID!, $ref: String!, $name: String!) {
      node(id: $repo) { ... on Repository {
        ref(qualifiedName: $ref) { id target { oid } associatedPullRequests(first: 1, states: OPEN) { nodes { number } } }
        pullRequests(first: 1, states: OPEN, baseRefName: $name) { nodes { number } }
      } }
    }
    """

    static let deleteBranch = """
    mutation($id: ID!) { deleteRef(input: {refId: $id}) { clientMutationId } }
    """

    static let restoreBranch = """
    mutation($repo: ID!, $ref: String!, $commit: GitObjectID!) {
      createRef(input: {repositoryId: $repo, name: $ref, oid: $commit}) { clientMutationId }
    }
    """
}

extension GitHubAPI {
    public func delete(_ branch: HeadBranch) async throws {
        let data: BranchUseData = try await post(Queries.branchUse, variables: [
            "repo": branch.repository, "ref": "refs/heads/\(branch.name)", "name": branch.name,
        ])
        guard let use = data.node else { throw GitHubError.graphQL("GitHub couldn’t find that repo") }
        if let blocker = use.blocker(for: branch) { throw GitHubError.graphQL(blocker) }
        guard let ref = use.ref else { return }
        try await change(Queries.deleteBranch, ["id": ref.id])
    }

    public func restore(_ branch: HeadBranch) async throws {
        try await change(Queries.restoreBranch, ["repo": branch.repository, "ref": "refs/heads/\(branch.name)", "commit": branch.commit])
    }
}
