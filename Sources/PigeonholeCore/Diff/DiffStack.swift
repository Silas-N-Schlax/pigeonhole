import Foundation
import PigeonholeDiff

/// The PRs this one is stacked with: moving between them, tying them
/// together, and merging as many as you like.
extension DiffSession {
    /// The one you're on.
    var layer: StackLayer? { stack?.layer(details?.number ?? pullRequest?.number) }

    var isStacked: Bool { layer?.isStacked == true }

    /// Which one this is, counting from the bottom.
    var stackPosition: (index: Int, count: Int)? {
        guard isStacked, let layers = stack?.layers, let index = layers.firstIndex(where: { $0.number == layer?.number }) else { return nil }
        return (index + 1, layers.count)
    }

    func loadStack() async {
        guard let pr = pullRequest else { return }
        let asked = branch
        // Extra to the PR itself, so if it can't be had the rest goes on.
        guard let fresh = try? await services.client().fetchStack(owner: pr.owner, repo: pr.repo, number: pr.number) else {
            if !Task.isCancelled, asked == branch, stack?.layer(pr.number) == nil { stack = nil }
            return
        }
        guard !Task.isCancelled, asked == branch, pullRequest?.number == pr.number else { return }
        if fresh != stack { stack = fresh }
    }

    // MARK: - Moving

    /// The same as going there with ⌘K, but stays on the PR.
    func go(to layer: StackLayer) {
        guard layer.number != self.layer?.number, let target = target(for: layer), let stack else { return }
        guard let onGoTo else { return services.openWindow(target) }
        onGoTo(target, stack)
    }

    func stepStack(up: Bool) {
        guard let layers = stack?.layers, let index = layers.firstIndex(where: { $0.number == layer?.number }) else { return }
        let next = index + (up ? 1 : -1)
        if layers.indices.contains(next) { go(to: layers[next]) }
    }

    func target(for layer: StackLayer) -> DiffTarget? {
        pullRequest.map { services.target(layer.pullRequest(owner: $0.owner, repo: $0.repo)) }
    }

    /// Opens on the PR, with its neighbors already listed.
    public func open(in stack: PullRequestStack) {
        self.stack = stack
        overlay = .pullRequest
    }

    // MARK: - Tying together

    var canChangeStack: Bool { details?.canMerge == true && !isBusy }

    /// Makes the stack, or adds what's been built on top of it since.
    func makeStack() {
        guard canChangeStack, let stack, let pr = pullRequest, !stack.loose.isEmpty else { return }
        let numbers = stack.loose.map(\.number)
        change(saying: stack.number == nil ? "Made a stack of \(numbers.count) PRs" : "Added \(plural(numbers.count, "PR")) to the stack") { client in
            if let number = stack.number {
                try await client.add(numbers, toStack: number, owner: pr.owner, repo: pr.repo)
            } else {
                try await client.makeStack(owner: pr.owner, repo: pr.repo, of: numbers)
            }
        }
    }

    func unstack() {
        guard canChangeStack, let number = stack?.number, let pr = pullRequest else { return }
        (isConfirmingMerge, isMergeMenuOpen) = (false, false)
        change(saying: "Unstacked. The PRs are all still here") { try await $0.unstack(number, owner: pr.owner, repo: pr.repo) }
    }

    private func change(saying text: String, _ work: @escaping (GitHubClient) async throws -> Void) {
        // Busy from this moment, so a double press can't send it twice.
        pending += 1
        Task {
            defer { pending -= 1 }
            do {
                try await work(services.client())
                await loadStack()
                show(text)
            } catch { show(error) }
        }
    }

    // MARK: - Merging

    /// What a merge would take: the one you picked, or are on, and all
    /// below it.
    var landing: [StackLayer] { stack?.landing(upTo: mergeUpTo ?? layer?.number) ?? [] }

    var landingBlocker: String? { landing.lazy.compactMap(\.blocker).first }

    /// What could go now, when the one you're on can't.
    var readyBelow: [StackLayer] {
        let ready = stack?.ready ?? []
        return ready.count < landing.count ? ready : []
    }

    func startStackMerge(upTo number: Int? = nil) {
        if let number { mergeUpTo = number }
        guard details?.canMerge == true, !landing.isEmpty, landingBlocker == nil else { return }
        isMergeMenuOpen = false
        // A push that lands while you decide isn't what you said yes to.
        stackHeads = landing.map(\.headCommit)
        isConfirmingMerge = true
    }

    func mergeStack() {
        guard isConfirmingMerge, !isBusy, let top = landing.last, let pr = pullRequest else { return }
        let (wanted, method) = (landing, mergeMethod)
        pending += 1
        isMergingStack = true
        Task {
            defer { (pending, isMergingStack) = (pending - 1, false) }
            do {
                let client = try await services.client()
                let fresh = try await client.fetchStack(owner: pr.owner, repo: pr.repo, number: top.number)
                let landing = fresh?.landing(upTo: top.number) ?? []
                guard landing.map(\.number) == wanted.map(\.number), landing.map(\.headCommit) == stackHeads,
                      landing.allSatisfy({ $0.blocker == nil }) else {
                    isConfirmingMerge = false
                    if let fresh { stack = fresh }
                    return show(GitFailure("The stack changed while you were deciding. Have another look."))
                }
                let outcome = try await client.mergeStack(upTo: top, method: method, owner: pr.owner, repo: pr.repo)
                (isConfirmingMerge, mergeUpTo) = (false, nil)
                await loadDetails()
                await loadStack()
                services.didChange()
                let count = plural(wanted.count, "PR")
                show(outcome == .merged ? "Merged \(count) into \(fresh?.base ?? "the base branch")" : "Added \(count) to the merge queue")
            } catch {
                isConfirmingMerge = false
                await loadStack()
                show(error)
            }
        }
    }
}
