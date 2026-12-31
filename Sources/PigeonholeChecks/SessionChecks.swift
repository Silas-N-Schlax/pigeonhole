import AppKit
@testable import PigeonholeCore
@testable import PigeonholeDiff

private final class DiffGitHub: GitHubClient, @unchecked Sendable {
    var details: PullRequestDetails?
    var sent: [String] = []
    var refuses = false
    var answer: ((Int) async throws -> PullRequestDetails)?
    var diffFails = false
    var stack: PullRequestStack?
    var diff = "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b\n"
    var contents: [String: String] = [:]
    var asked: [String] = []
    var isSlow = false

    func fetchContents(owner: String, repo: String, commit: String, paths: [String]) async throws -> [String: String] {
        asked.append("\(commit) \(paths.joined(separator: " "))")
        if isSlow { try? await Task.sleep(for: .milliseconds(60)) }
        return contents
    }
    func fetchBoard() async throws -> Board { Board(viewer: "sam", mine: [], reviews: []) }
    func fetchRepos() async throws -> RepoCatalog { .empty }
    func fetchDetails(owner: String, repo: String, number: Int) async throws -> PullRequestDetails {
        if let answer { return try await answer(number) }
        guard let details else { throw GitHubError.http(404) }
        return details
    }
    func fetchDiff(owner: String, repo: String, number: Int) async throws -> [FileDiff] {
        if diffFails { throw GitHubError.http(406) }
        return DiffParser.parse(Data(diff.utf8))
    }
    func fetchDiff(owner: String, repo: String, commit: String) async throws -> [FileDiff] {
        try await fetchDiff(owner: owner, repo: repo, number: 0)
    }
    private func note(_ text: String) throws {
        if refuses { throw GitHubError.graphQL("No thanks") }
        sent.append(text)
    }
    func reply(to thread: String, body: String) async throws { try note("reply \(thread) \(body)") }
    func comment(on pullRequest: String, body: String) async throws { try note("comment \(body)") }
    func resolve(thread: String) async throws { try note("resolve \(thread)") }
    func fetchReviewers(owner: String, repo: String) async throws -> [ReviewerChoice] {
        [ReviewerChoice(id: "T1", name: "Team", isTeam: true), ReviewerChoice(id: "U1", name: "sam"), ReviewerChoice(id: "U2", name: "luke"), ReviewerChoice(id: "U3", name: "dana")]
    }
    func ask(_ reviewers: [ReviewerChoice], toReview pullRequest: String) async throws {
        try note("ask \(reviewers.map(\.id).joined(separator: ",")) on \(pullRequest)")
    }
    func markReady(_ pullRequest: String) async throws { try note("ready \(pullRequest)") }
    func review(_ pullRequest: String, verdict: ReviewVerdict, body: String, commit: String) async throws {
        try note("\(verdict.rawValue) \(pullRequest) at \(commit): \(body)")
    }
    func fetchStack(owner: String, repo: String, number: Int) async throws -> PullRequestStack? { stack }
    func makeStack(owner: String, repo: String, of numbers: [Int]) async throws { try note("stack \(numbers)") }
    func add(_ numbers: [Int], toStack stack: Int, owner: String, repo: String) async throws { try note("add \(numbers) to \(stack)") }
    func unstack(_ stack: Int, owner: String, repo: String) async throws { try note("unstack \(stack)") }
    func mergeStack(upTo layer: StackLayer, method: MergeMethod, owner: String, repo: String) async throws -> StackMergeOutcome {
        try note("merge up to \(layer.number) at \(layer.headCommit)")
        return .merged
    }
    func merge(_ pullRequest: PullRequestDetails, method: MergeMethod, title: String?) async throws {
        try note("merge \(method.rawValue) \(title ?? "-") \(pullRequest.headCommit)")
    }
    func delete(_ branch: HeadBranch) async throws { try note("delete \(branch.name)") }
    func restore(_ branch: HeadBranch) async throws { try note("restore \(branch.name) at \(branch.commit)") }
}

private func headBranch(tip: String? = "abc", canChange: Bool = true) -> HeadBranch {
    HeadBranch(repository: "R", name: "menus", commit: "abc", tip: tip, canChange: canChange)
}

@MainActor
private func windowOnBranch(_ branch: HeadBranch, state: PullRequestDetails.State = .merged) async -> (DiffSession, DiffGitHub) {
    let github = DiffGitHub()
    github.details = details(state: state)
    github.details?.headBranch = branch
    let window = session(DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .gitHub, pullRequest: pullRequest()), github: github)
    await window.settle()
    return (window, github)
}

private func layer(_ number: Int, head: String = "h", draft: Bool = false, state: PullRequestDetails.State = .open, mergeState: String = "CLEAN",
                   decision: ReviewDecision? = nil, checks: CheckState = .passing, stacked: Bool = true) -> StackLayer {
    StackLayer(id: "PR\(number)", number: number, title: "Layer \(number)", url: URL(string: "https://github.com/acme/web/pull/\(number)")!, author: "sam",
               branch: "b\(number)", base: "b\(number - 1)", headCommit: head, state: state, isDraft: draft, mergeState: mergeState,
               reviewDecision: decision, checks: checks, isStacked: stacked)
}

private func pullRequest(author: String = "sam", branch: String = "menus", fork: String? = nil, number: Int = 7) -> PullRequest {
    PullRequest(
        id: "PR\(number)", number: number, title: "Event menus", url: URL(string: "https://github.com/acme/web/pull/7")!,
        owner: "acme", repo: "web", branch: branch, author: author, isDraft: false, updatedAt: base,
        reviewDecision: nil, pendingReviewers: 0, approvals: 0, unresolvedThreads: 0, checks: .passing, additions: 1, deletions: 1,
        fork: fork
    )
}

private func details(
    state: PullRequestDetails.State = .open, draft: Bool = false, mergeable: PullRequestDetails.Mergeable = .yes,
    mergeState: String = "CLEAN", decision: ReviewDecision? = nil, checks: CheckState = .passing,
    reviewers: [Reviewer] = [], methods: [MergeMethod] = MergeMethod.allCases, canMerge: Bool = true,
    number: Int = 7, headCommit: String = "abc", threads: [CommentThread] = [], author: String = "sam"
) -> PullRequestDetails {
    PullRequestDetails(
        id: "PR\(number)", number: number, title: "Event menus", body: "", url: URL(string: "https://github.com/acme/web/pull/7")!,
        state: state, isDraft: draft, createdAt: base, author: Person(login: author), base: "main", head: "menus", headCommit: headCommit,
        mergeable: mergeable, mergeState: mergeState, reviewDecision: decision, checks: checks, reviewers: reviewers, threads: threads,
        commits: [Commit(id: "abc", shortID: "abc", subject: "Add menus", author: "sam", email: "", date: base, isPushed: true, isOwn: true)],
        methods: methods, canMerge: canMerge
    )
}

@MainActor
private func session(_ target: DiffTarget, github: DiffGitHub = DiffGitHub(), pr: PullRequest? = nil) -> DiffSession {
    let defaults = UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!
    return DiffSession(target: target, settings: DiffSettings(defaults), services: DiffServices(
        client: { github }, pullRequest: { _, _ in pr }, places: { [] }, viewer: { Person(login: "sam") }, didChange: {}, openWindow: { _ in }, openSettings: {},
        isDark: { true }, highlighter: SyntaxHighlighter(nil), openURL: { _ in }
    ))
}

@MainActor
private func session(in repo: ScratchRepo) -> DiffSession {
    session(DiffTarget(owner: "acme", repo: "web", branch: "main", source: .checkout(repo.url)))
}

/// One change in the middle of a 40 line file, as GitHub sends it.
private func longFile() -> DiffGitHub {
    let github = DiffGitHub()
    github.diff = "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -19,3 +19,3 @@\n line 19\n-line 20\n+twenty\n line 21\n"
    github.contents = ["x": lines(1...40, changing: [20: "twenty"])]
    return github
}

@MainActor
func sessionChecks() async {
    await check("staging down a list opens the next file, and changes stage one at a time") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        for name in ["a", "b", "c"] { try scratch.write("\(name).txt", lines(1...20)) }
        try scratch.commit("Start")
        for name in ["a", "b", "c"] { try scratch.write("\(name).txt", lines(1...20, changing: [3: "x", 15: "y"])) }
        let window = session(in: scratch)
        await window.settle()
        expect(window.file?.path == "a.txt" && window.pane.changes.count == 2, "opens the first file")
        expect(window.pane.current?.change == 0, "on its first change")
        window.perform(.nextChange)
        expect(window.pane.current?.change == 1, "down goes to the second")
        window.perform(.nextChange)
        expect(window.pane.current?.change == 0 && window.file?.path == "a.txt", "then wraps, in the same file")
        window.perform(.stageFile)
        await window.settle()
        expect(window.staged.map(\.path) == ["a.txt"] && window.file?.id == "work|b.txt", "\(window.file?.id ?? "-")")
        window.perform(.stageChange)
        await window.settle()
        expect(window.staged.map(\.path) == ["a.txt", "b.txt"] && window.file?.id == "work|b.txt", "half of b is staged")
        expect(window.pane.changes.count == 1, "one change left")
        window.perform(.undoChange)
        await window.settle()
        expect(window.work.map(\.path) == ["c.txt"] && window.toast?.canUndo == true, "undid the other half")
        window.perform(.undoLast)
        await window.settle()
        expect(window.work.map(\.path) == ["b.txt", "c.txt"], "and put it back")
        window.perform(.nextFile)
        window.perform(.nextFile)
        window.perform(.nextFile)
        expect(window.file?.path == "c.txt", "stops at the last file")
        window.stop()
    }

    await check("commit, reset and amend, each undoable, with the message kept") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.write("a.txt", "2\n")
        try scratch.write("b.txt", "new\n")
        let window = session(in: scratch)
        await window.settle()
        window.perform(.commit)
        await window.settle()
        expect(window.messageShake == 1 && window.history.count == 1, "no message, no commit")
        window.message = "  Second  "
        window.perform(.commit)
        await window.settle()
        expect(window.history.first?.subject == "Second" && window.message.isEmpty && window.status?.isClean == true, "committed all")
        window.perform(.undoLast)
        await window.settle()
        expect(window.history.count == 1 && window.message == "  Second  ".trimmingCharacters(in: .whitespaces), "undo brings the words back")
        expect(window.staged.isEmpty && window.work.count == 2, "and nothing is staged, as before")
        window.perform(.commit)
        await window.settle()
        window.perform(.reset)
        await window.settle()
        expect(window.history.count == 1 && window.staged.count == 2 && window.message == "Second", "reset leaves it staged")
        window.perform(.commit)
        await window.settle()
        try scratch.write("b.txt", "newer\n")
        await window.settle()
        window.perform(.stageAll)
        await window.settle()
        window.perform(.amend)
        await window.settle()
        expect(window.history.map(\.subject) == ["Second", "Start"], "amend keeps the message")
        expect(try scratch.sh("show", "HEAD:b.txt") == "newer\n", "and takes what was staged")
        window.stop()
    }

    await check("pull, push, and refusing to rewrite what's pushed") {
        let origin = try ScratchRepo(bare: true)
        let one = try ScratchRepo(clonedFrom: origin)
        defer { [origin, one].forEach { $0.remove() } }
        try one.write("a.txt", "1\n")
        try one.commit("Start")
        try one.sh("push", "-q", "-u", "origin", "main")
        let two = try ScratchRepo(clonedFrom: origin)
        defer { two.remove() }
        try two.write("b.txt", "2\n")
        try two.commit("From elsewhere")
        try two.sh("push", "-q")
        try one.write("c.txt", "3\n")
        try one.commit("From here")
        let window = session(in: one)
        await window.checkForUpdates(quietly: true)
        await window.settle()
        expect(window.sync.incoming.map(\.subject) == ["From elsewhere"] && window.sync.outgoing.count == 1, "\(window.sync)")
        expect(window.isOnDefaultBranch, "knows this is main")
        window.perform(.push)
        await window.settle()
        expect(window.toast?.isError == true && window.toast?.text.contains("Pull first") == true, "\(window.toast?.text ?? "-")")
        window.toast = nil
        window.pullThenPush()
        await window.settle()
        expect(window.sync.incoming.isEmpty && window.sync.outgoing.isEmpty, "\(window.sync)")
        let count = window.history.count
        window.perform(.reset)
        await window.settle()
        expect(window.history.count == count && window.toast?.isError == true, "won't undo a pushed commit")
        window.stop()
    }

    await check("history shows the branch as a whole, then each commit") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.sh("switch", "-q", "-c", "menus")
        try scratch.write("a.txt", "2\n")
        try scratch.commit("Two")
        try scratch.write("b.txt", "b\n")
        try scratch.commit("Bee")
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .checkout(scratch.url)))
        await window.settle()
        expect(window.scope == .everything && window.pane.files.map(\.path) == ["a.txt", "b.txt"], "\(window.pane.files.map(\.path))")
        window.look(at: .commit(window.ownCommits[1].id))
        await window.settle()
        expect(window.pane.files.map(\.path) == ["a.txt"], "one commit's files")
        expect(!window.isOnDefaultBranch, "a branch isn't main")
        window.stop()
        let reader = session(DiffTarget(owner: "acme", repo: "web", branch: "main", source: .branch(in: scratch.url)))
        await reader.settle()
        expect(!reader.isUncommitted && reader.history.count == 1, "another branch reads without checking it out")
        reader.perform(.commit)
        reader.perform(.stageAll)
        reader.perform(.changes)
        await reader.settle()
        let current = try scratch.sh("branch", "--show-current")
        expect(!reader.isUncommitted && current == "menus\n", "and can't be changed")
    }

    await check("a new branch cut from another opens on nothing, not the other's work") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.sh("switch", "-q", "-c", "parent")
        try scratch.write("b.txt", "b\n")
        try scratch.commit("Parent's")
        try scratch.sh("switch", "-q", "-c", "fresh")
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "fresh", source: .checkout(scratch.url)))
        await window.settle()
        expect(window.isUncommitted && window.pane.files.isEmpty, "\(window.scope) \(window.pane.files.map(\.path))")
        window.perform(.history)
        await window.settle()
        expect(window.scope == .everything && window.pane.files.isEmpty, "\(window.scope) \(window.pane.files.map(\.path))")
        window.stop()
    }

    await check("a new branch that isn't checked out shows nothing, not the latest commit") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.sh("branch", "fresh")
        let reader = session(DiffTarget(owner: "acme", repo: "web", branch: "fresh", source: .branch(in: scratch.url)))
        await reader.settle()
        expect(reader.scope == .everything && reader.pane.files.isEmpty, "\(reader.scope) \(reader.pane.files.map(\.path))")
        reader.stop()
    }

    await check("a PR that isn't on this Mac reads from GitHub, replies, resolves and merges") {
        let github = DiffGitHub()
        github.details = details(methods: [.merge, .rebase])
        let pr = pullRequest()
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .gitHub, pullRequest: pr), github: github)
        await window.settle()
        expect(window.history.map(\.subject) == ["Add menus"] && window.pane.files.map(\.path) == ["x"], "commits and diff")
        expect(window.mergeMethod == .merge, "squash isn't allowed here, so the next one")
        let replied = await window.send { try await $0.reply(to: "T1", body: "Done") }
        expect(replied && github.sent == ["reply T1 Done"], "\(github.sent)")
        github.refuses = true
        window.startMerge()
        let refused = await window.merge(title: "Event menus (#7)")
        expect(!refused && window.details?.state == .open && window.toast?.text == "No thanks", "a refusal says why")
        github.refuses = false
        let merged = await window.merge(title: "Event menus (#7)")
        expect(merged && window.details?.state == .merged && github.sent.last == "merge MERGE Event menus (#7) abc", "\(github.sent)")
    }

    await check("merging offers to delete the branch") {
        let (window, _) = await windowOnBranch(headBranch(), state: .open)
        expect(window.branchAction == nil, "not while it's open")
        window.startMerge()
        expect(await window.merge(title: "T") && window.branchAction == .delete, "\(String(describing: window.branchAction))")
    }

    await check("a PR closed without merging offers it too") {
        let (window, _) = await windowOnBranch(headBranch(), state: .closed)
        expect(window.branchAction == .delete, "like GitHub")
    }

    await check("deleting a branch swaps the button for Restore") {
        let (window, github) = await windowOnBranch(headBranch())
        expect(await window.changeBranch() && github.sent == ["delete menus"], "\(github.sent)")
        expect(window.branchAction == .restore && window.toast?.text == "Deleted menus", "even while GitHub's answer lags")
    }

    await check("restoring puts the branch back where the PR left it") {
        let (window, github) = await windowOnBranch(headBranch(tip: nil))
        expect(window.branchAction == .restore, "gone already, as when a repo deletes them itself")
        expect(await window.changeBranch() && github.sent == ["restore menus at abc"], "\(github.sent)")
        expect(window.branchAction == .delete && window.toast?.text == "Restored menus", "and Delete is back")
    }

    await check("a refused delete says why and keeps the button") {
        let (window, github) = await windowOnBranch(headBranch())
        github.refuses = true
        expect(await !window.changeBranch() && window.branchAction == .delete && window.toast?.text == "No thanks", "\(String(describing: window.toast))")
    }

    await check("no branch button where you can't push") {
        let (window, github) = await windowOnBranch(headBranch(canChange: false))
        let changed = await window.changeBranch()
        expect(window.branchAction == nil && !changed && github.sent.isEmpty, "nothing to press")
    }

    await check("no delete button once the branch has newer commits") {
        let (window, _) = await windowOnBranch(headBranch(tip: "newer"))
        expect(window.branchAction == nil, "they aren't on main")
    }

    check("reads a PR's branch from GitHub's answer") {
        func branch(_ ref: String, permission: String = "WRITE", name: String = "x") throws -> HeadBranch {
            let json = #"{"id":"R","viewerPermission":"\#(permission)","defaultBranchRef":{"name":"main"}}"#
            let repository = try JSONDecoder().decode(HeadBranch.Repository.self, from: Data(json.utf8))
            let ref = try JSONDecoder().decode(HeadBranch.Ref?.self, from: Data(ref.utf8))
            return HeadBranch(repository, name: name, commit: "h", ref: ref)
        }
        let here = #"{"target":{"oid":"h"},"refUpdateRule":null}"#
        expect(try branch(here).action == .delete, "there")
        expect(try branch("null").action == .restore, "gone")
        expect(try branch(here, permission: "READ").action == nil, "read only")
        expect(try branch(here, name: "main").action == nil, "a fork's own main")
        expect(try branch(#"{"target":{"oid":"h"},"refUpdateRule":{"allowsDeletions":false}}"#).action == nil, "protected")
    }

    check("won't delete a branch another open PR needs") {
        func blocker(tip: String = "abc", from: String = "", onto: String = "") throws -> String? {
            let json = #"{"ref":{"id":"REF","target":{"oid":"\#(tip)"},"associatedPullRequests":{"nodes":[\#(from)]}},"pullRequests":{"nodes":[\#(onto)]}}"#
            return try JSONDecoder().decode(BranchUse.self, from: Data(json.utf8)).blocker(for: headBranch())
        }
        expect(try blocker() == nil, "nobody does")
        expect(try blocker(onto: #"{"number":8}"#) == "#8 is still open on top of menus", "deleting would close it")
        expect(try blocker(from: #"{"number":9}"#) == "#9 is still open from menus", "same branch, new PR")
        expect(try blocker(tip: "newer") == "menus has newer commits that aren’t in this PR", "pushed since")
    }

    check("says whether a PR can merge, and why not") {
        func reason(_ pr: PullRequestDetails) -> String { (pr.readiness.isReady ? "yes: " : "no: ") + pr.readiness.reason }
        let (dana, priya) = (Person(login: "Dana"), Person(login: "Priya"))
        let cases: [(PullRequestDetails, String)] = [
            (details(decision: .approved, reviewers: [Reviewer(person: dana, verdict: .approved)]), "yes: Dana approved, CI passing"),
            (details(mergeState: "UNSTABLE", checks: .failing), "yes: CI failing"),
            (details(checks: .none), "yes: Nothing is in the way"),
            (details(draft: true, mergeState: "BLOCKED"), "no: It’s still a draft"),
            (details(mergeable: .conflicting, mergeState: "DIRTY"), "no: It conflicts with main"),
            (details(mergeState: "BLOCKED", decision: .changesRequested, reviewers: [Reviewer(person: priya, verdict: .changesRequested)]), "no: Priya asked for changes"),
            (details(mergeState: "BLOCKED", decision: .reviewRequired, reviewers: [Reviewer(person: priya, verdict: .waiting)]), "no: Waiting on Priya"),
            (details(mergeState: "BLOCKED", decision: .approved, checks: .failing), "no: CI is failing"),
            (details(mergeState: "BEHIND"), "no: It needs the latest main first"),
            (details(mergeable: .unknown, mergeState: "UNKNOWN"), "no: GitHub is still checking it"),
            (details(canMerge: false), "no: You can’t merge in this repo"),
            (details(state: .merged), "no: It’s on main"),
        ]
        for (pr, wanted) in cases { expect(reason(pr) == wanted, "\(reason(pr)), not \(wanted)") }
    }

    check("line comments sit inside the review they were left in, oldest first") {
        let (dana, sam) = (Person(login: "dana"), Person(login: "sam"))
        func thread(_ id: String, _ hours: Double, in review: String?, resolved: Bool = false) -> CommentThread {
            var thread = CommentThread(id: id, path: "a.rb", line: 1, isResolved: resolved, comments: [Comment(id: id + "c", author: dana, body: id, date: base.addingTimeInterval(hours * 3_600))])
            thread.review = review
            return thread
        }
        var words = CommentThread(id: "R1", comments: [Comment(id: "R1", author: dana, body: "Two things", date: base.addingTimeInterval(7_200))])
        words.review = "R1"
        let note = CommentThread(id: "n", comments: [Comment(id: "n", author: sam, body: "hi", date: base)])
        var pr = details(threads: [note, thread("one", 1, in: "R1"), words, thread("two", 1.5, in: "R1", resolved: true), thread("alone", 5, in: nil), thread("gone", 6, in: "R2", resolved: true)])
        pr.reviews = [
            PullRequestReview(id: "R1", author: dana, date: base.addingTimeInterval(7_200), verdict: .changesRequested),
            PullRequestReview(id: "R2", author: dana, date: base.addingTimeInterval(21_600), verdict: .commented),
            PullRequestReview(id: "R3", author: sam, date: base.addingTimeInterval(25_000), verdict: .commented),
        ]
        func shape(_ showsResolved: Bool) -> [String] {
            pr.conversation(showsResolved: showsResolved).map { "\($0.id): \($0.words?.body ?? "-") [\($0.threads.map(\.id).joined(separator: " "))]" }
        }
        expect(shape(false) == ["n: hi []", "R1: Two things [one]", "alone: - [alone]"], "\(shape(false))")
        let review = pr.conversation(showsResolved: true)[1]
        expect(review.place(of: "one") == "R1" && review.place(of: "two") == "thread two" && review.place(of: "alone") == nil, "the first shows whose review it is")
        expect(shape(true) == ["n: hi []", "R1: Two things [one two]", "alone: - [alone]", "R2: - [gone]"], "\(shape(true))")
    }

    check("a comment shows the lines it's about, numbered") {
        let hunk = "@@ -10,5 +10,5 @@ def total\n a\n b\n-c\n+d\n e\n\\ No newline at end of file"
        let short = ExcerptLine.excerpt(of: hunk)
        expect(short.map(\.text) == ["b", "c", "d", "e"] && short.map(\.number) == [11, 12, 12, 13], "\(short)")
        expect(short.map(\.kind) == [.context, .removed, .added, .context], "kinds")
        expect(ExcerptLine.excerpt(of: hunk, count: 2).map(\.text) == ["d", "e"], "just the lines picked")
        expect(ExcerptLine.excerpt(of: "").isEmpty, "none")
    }

    check("reads GitHub's answer about a PR") {
        let who = #"{"login":"dana","avatarUrl":"https://avatars.githubusercontent.com/u/1"}"#
        let json = """
        {"data":{"repository":{"squashMergeAllowed":true,"mergeCommitAllowed":false,"rebaseMergeAllowed":true,"viewerPermission":"WRITE","pullRequest":{
        "id":"P","number":7,"title":"T","body":"B","url":"https://github.com/a/b/pull/7","state":"OPEN","isDraft":false,"createdAt":"2026-12-01T10:00:00Z",
        "headRefOid":"h","baseRefName":"main","headRefName":"x","mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewDecision":"APPROVED","author":null,
        "reviewRequests":{"nodes":[{"requestedReviewer":{"login":"team","avatarUrl":null}},{"requestedReviewer":null}]},
        "latestOpinionatedReviews":{"nodes":[{"state":"APPROVED","author":\(who)}]},
        "comments":{"nodes":[{"id":"c","body":"later","createdAt":"2026-12-03T10:00:00Z","author":\(who)}]},
        "reviews":{"nodes":[{"id":"r0","body":"","state":"CHANGES_REQUESTED","createdAt":"2026-12-01T10:00:00Z","author":\(who)}]},
        "reviewThreads":{"nodes":[{"id":"t","isResolved":false,"path":"a.rb","line":null,"originalLine":3,"diffSide":"LEFT","viewerCanReply":true,"viewerCanResolve":true,
          "comments":{"nodes":[{"id":"tc","pullRequestReview":{"id":"r0"},"body":"why","diffHunk":"@@ -1 +1 @@\\n a\\n-  gone","createdAt":"2026-12-02T10:00:00Z","author":null}]}}]},
        "commits":{"totalCount":120,"nodes":[{"commit":{"oid":"h","abbreviatedOid":"h","messageHeadline":"M","committedDate":"2026-12-01T10:00:00Z","author":{"name":"N","user":null},"statusCheckRollup":{"state":"SUCCESS"}}}]}}}}}
        """
        let pr = try GraphQL.decode(DetailsData.self, from: Data(json.utf8)).details!
        expect(pr.author.login == "ghost" && pr.canMerge && pr.methods == [.squash, .rebase], "basics")
        expect(pr.threads.map(\.id) == ["t", "c"], "oldest first, empty reviews dropped: \(pr.threads.map(\.id))")
        expect(pr.conversation().map(\.id) == ["r0", "c"] && pr.conversation()[0].threads.map(\.id) == ["t"] && pr.reviews[0].verdict == .changesRequested, "inside its review")
        expect(pr.threads[0].snippet == "gone" && pr.threads[0].isOnOldSide && pr.unresolvedCount == 1, "the line it's about")
        expect(pr.reviewers.map(\.verdict) == [.approved, .waiting] && pr.commitCount == 120 && pr.checks == .passing, "\(pr.reviewers)")
    }

    await check("Show whole file works on a PR that isn't on this Mac") {
        let github = longFile()
        github.details = details()
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .gitHub, pullRequest: pullRequest()), github: github)
        window.settings.showsWholeFile = false
        await window.checkForUpdates(quietly: true)
        await window.settle()
        expect(window.pane.files.first?.isWhole == false && github.asked.isEmpty, "only changes costs nothing extra")
        window.perform(.wholeFile)
        await window.settle()
        expect(window.pane.files.first?.isWhole == true, "all of it")
        expect(window.pane.rows.count == 42, "\(window.pane.rows.count) rows")
        expect(github.asked == ["abc x"], "as of the PR's own commit, once: \(github.asked)")
        window.perform(.wholeFile)
        window.perform(.wholeFile)
        await window.settle()
        expect(github.asked.count == 1 && window.pane.rows.count == 42, "and it's kept: \(github.asked)")
        window.stop()
    }

    await check("a PR opens on whole files when that's your setting") {
        let github = longFile()
        github.details = details()
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .gitHub, pullRequest: pullRequest()), github: github)
        await window.checkForUpdates(quietly: true)
        await window.settle()
        expect(window.pane.files.first?.isWhole == true, "\(window.pane.rows.count) rows")
        window.stop()
    }

    await check("staging leaves the history alone, and a commit from a terminal still shows") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.write("a.txt", "2\n")
        let window = session(in: scratch)
        await window.settle()
        let reads = window.historyReads
        window.toggle(window.work[0])
        await window.settle()
        expect(window.staged.count == 1 && window.historyReads == reads, "\(window.historyReads - reads) more reads")
        try scratch.commit("From a terminal")
        await window.settle()
        expect(window.history.first?.subject == "From a terminal", "\(window.history.map(\.subject))")
        try scratch.sh("branch", "-f", "elsewhere")
        await window.settle()
        expect(window.historyReads == reads + 2, "a ref that moved reads it again")
        window.stop()
    }

    await check("a window with a PR knows what it merges into") {
        let github = DiffGitHub()
        github.details = details()
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .gitHub, pullRequest: pullRequest()), github: github, pr: pullRequest())
        expect(window.mergesInto == nil, "not until GitHub says")
        await window.checkForUpdates(quietly: true)
        await window.settle()
        expect(window.mergesInto == "main", "\(window.mergesInto ?? "nil")")
        window.stop()
    }

    await check("cards find their folder, and a click does what Settings says") {
        let folder = URL(fileURLWithPath: "/tmp/web")
        let mine = pullRequest()
        let state = AppState(
            connect: { DiffGitHub() }, defaults: UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!,
            tagStore: TagStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            scanCheckouts: { _ in [
                Checkout(directory: folder, owner: "Acme", repo: "Web", branch: "menus", changedFiles: 2),
                Checkout(directory: URL(fileURLWithPath: "/tmp/site"), owner: "acme", repo: "site", branch: "main", isDefaultBranch: true, changedFiles: 1),
            ] }
        )
        await state.refresh()
        expect(state.target(for: .pullRequest(mine)).source == .checkout(folder), "matches whatever the case")
        expect(state.target(for: .pullRequest(pullRequest(branch: "other"))).source == .gitHub, "no folder, so GitHub")
        let fork = PullRequest(
            id: "F", number: 9, title: "F", url: mine.url, owner: "acme", repo: "site", branch: "main", author: "stranger", isDraft: false,
            updatedAt: base, reviewDecision: nil, pendingReviewers: 0, approvals: 0, unresolvedThreads: 0, checks: .none, additions: 0, deletions: 0, fork: "stranger/site"
        )
        expect(state.target(for: .pullRequest(fork)).source == .gitHub, "a fork's main isn't your main")
        expect(state.visible(in: .inProgress).map(\.title) == ["main"], "edited main gets a card")
        expect(state.places.map(\.title) == ["main", "menus"], "\(state.places.map(\.title))")
        var opened: [String] = []
        state.onOpenDiff = { opened.append($0.branch) }
        state.open(.pullRequest(mine))
        expect(opened == ["menus"], "opens the diff by default")
    }

    await check("a PR out in two folders opens the one you're working in") {
        func folder(_ name: String, _ files: Int, _ changedAt: Date? = nil) -> Checkout {
            Checkout(directory: URL(fileURLWithPath: "/tmp/\(name)"), owner: "acme", repo: "web", branch: "menus", changedFiles: files, changedAt: changedAt)
        }
        @MainActor func opened(_ folders: [Checkout]) async -> String? {
            let state = AppState(
                connect: { DiffGitHub() }, defaults: UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!,
                tagStore: TagStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                scanCheckouts: { _ in folders }
            )
            await state.refresh()
            return state.target(for: .pullRequest(pullRequest())).folder?.lastPathComponent
        }
        expect(await opened([folder("clone", 0), folder("tree", 4, base)]) == "tree", "the one with changes")
        expect(await opened([folder("old", 9, base), folder("new", 1, base + 60)]) == "new", "the one saved last")
        expect(await opened([folder("clone", 0), folder("tree", 0)]) == "clone", "the first, with nothing in either")
    }

    await check("a worktree with no branch out shows its PR beside what's uncommitted") {
        let origin = try ScratchRepo(bare: true)
        let scratch = try ScratchRepo(clonedFrom: origin)
        defer { [origin, scratch].forEach { $0.remove() } }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.sh("push", "-q", "origin", "main")
        try scratch.sh("switch", "-q", "-c", "menus")
        try scratch.write("a.txt", "2\n")
        try scratch.commit("Menus")
        try scratch.sh("push", "-q", "origin", "menus")
        try scratch.sh("checkout", "-q", "--detach", "origin/menus")
        try scratch.write("b.txt", "new\n")
        let github = DiffGitHub()
        github.details = details()
        let target = DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .checkout(scratch.url), pullRequest: pullRequest())
        let window = session(target, github: github, pr: nil)
        await window.settle()
        await window.loadDetails()
        await window.settle()
        expect(window.branch == "menus" && window.isDetached, window.branch)
        expect(window.pullRequest?.number == pullRequest().number, "has its PR")
        expect(window.isUncommitted && window.files.map(\.path) == ["b.txt"], "\(window.files.map(\.path))")
        await window.reload()
        expect(window.details != nil, "keeps the PR through a refresh")
        window.look(at: .everything)
        await window.settle()
        expect(window.pane.files.map(\.path) == ["a.txt"], "\(window.pane.files.map(\.path))")
        window.perform(.push)
        await window.settle()
        expect(window.toast?.isError == true, "still nothing to push from")
        window.stop()
    }

    check("key presses name the same shortcuts the settings show") {
        expect(KeyCombo(keyCode: 1, modifiers: [.command, .shift], characters: "S") == KeyCombo("⇧⌘S"), "shifted letters")
        expect(KeyCombo(keyCode: 44, modifiers: [.shift], characters: "?") == KeyCombo("?"), "no shift on symbols")
        expect(KeyCombo(keyCode: 125, modifiers: [.command, .numericPad, .function], characters: "\u{F701}") == KeyCombo("⌘↓"), "arrows")
        expect(KeyCombo(keyCode: 15, modifiers: [.command, .option], characters: "r") == KeyCombo("⌥⌘R"), "option")
        expect(KeyCombo(keyCode: 53, modifiers: [], characters: "\u{1B}") == nil, "escape isn't yours to bind")
    }

    await check("keys: the same one closes what it opened, and text boxes keep theirs") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.write("a.txt", "2\n")
        let window = session(in: scratch)
        await window.settle()
        @MainActor func press(_ key: String, typing: Bool = false) -> Bool { window.handle(KeyCombo(key), isTyping: typing) }
        for (key, overlay) in [("⌘K", DiffOverlay.goTo), ("⌥⌘S", .stashes), ("?", .shortcuts)] {
            expect(press(key) && window.overlay == overlay, "\(key) opens")
            expect(press(key, typing: key != "?") && window.overlay == nil, "\(key) closes")
        }
        expect(!press("E", typing: true) && !press("Space", typing: true) && !press("↓", typing: true), "letters are for typing")
        expect(!press("⌘Z", typing: true) && !press("⌘⌫", typing: true), "so are undo and delete")
        _ = press("⌘K")
        window.menu.query = "side by"
        expect(window.menuRows.map(\.title) == ["Side by side"], "\(window.menuRows.map(\.title))")
        let wasSplit = window.settings.isSplit
        expect(press("↩", typing: true) && window.overlay == nil && window.settings.isSplit != wasSplit, "return runs it")
        _ = press("⌥⌘S")
        expect(!press("⌘⌫") && window.overlay == .stashes, "no discarding behind a sheet")
        expect(window.handle(nil, isEscape: true) && window.overlay == nil, "escape closes")
        expect(!window.handle(nil, isEscape: true), "then has nothing to do")
        _ = press("⌘I")
        window.overlay = .pullRequest
        window.replyingTo = "t"
        window.isConfirmingMerge = true
        window.overlay = nil
        expect(window.replyingTo == nil && !window.isConfirmingMerge && !window.handle(nil, isEscape: true), "closing leaves nothing behind")
        window.lastUndo = {}
        window.overlay = .stashes
        expect(press("⌘Z") && window.lastUndo == nil, "undo reaches past the stashes")
        window.overlay = nil
        await window.settle()
        window.perform(.history)
        expect(press("⌘L") && window.isUncommitted && window.awaitsMessage, "the box takes the cursor once it's back")
        window.isWritingMessage = true
        expect(!window.awaitsMessage, "once")
        window.isWritingMessage = false
        window.toast = nil
        expect(press("Space"), "space stages")
        await window.settle()
        expect(window.staged.count == 1, "staged")
        window.settings.setShortcut(KeyCombo("⌘K"), for: .stageFile)
        expect(press("⌘K") && window.overlay == nil, "a changed key does its new job")
        await window.settle()
        expect(window.staged.isEmpty, "unstaged")
        expect(press("⌘S") && window.overlay == .goTo, "and the other took its old one")
        window.stop()
    }

    check("formatting a comment, and reading one") {
        func press(_ format: MarkdownEditing, _ text: String, _ range: NSRange) -> (String, NSRange) {
            let change = format.apply(to: text, selection: range)
            return ((text as NSString).replacingCharacters(in: change.range, with: change.replacement), change.selection)
        }
        let bold = press(.bold, "so good", NSRange(location: 3, length: 4))
        expect(bold == ("so **good**", NSRange(location: 5, length: 4)), "bold")
        expect(press(.bold, bold.0, bold.1) == ("so good", NSRange(location: 3, length: 4)), "and back")
        expect(press(.list, "a\nb", NSRange(location: 0, length: 3)).0 == "- a\n- b", "list")
        expect(press(.list, "- a\n- b", NSRange(location: 0, length: 7)).0 == "a\nb", "list and back")
        expect(press(.code, "a\nb", NSRange(location: 0, length: 3)).0 == "```\na\nb\n```", "a block for two lines")
        let blocks = MarkdownBlock.parse("## Hi\n<!-- note -->\nOne\ntwo\n\n- [x] done\n  1. in\n> said\n> more\n```rb\nx = 1\n```\n---")
        expect(blocks == [
            .heading("Hi", level: 2), .paragraph("One\ntwo"), .item("done", marker: "☑", depth: 0), .item("in", marker: "1.", depth: 1),
            .quote("said\nmore"), .code("x = 1", language: "rb"), .rule,
        ], "\(blocks)")
    }

    await check("discarding never takes what it can't give back") {
        let (scratch, inner) = (try ScratchRepo(), try ScratchRepo())
        defer { [scratch, inner].forEach { $0.remove() } }
        try inner.write("lib.txt", "1\n")
        try inner.commit("Inner")
        try scratch.write("thing", "1\n")
        try scratch.write("d/a.txt", "1\n")
        try scratch.sh("-c", "protocol.file.allow=always", "submodule", "add", "-q", inner.url.path, "sub")
        try scratch.commit("Start")
        func refuses(_ path: String) async -> Bool {
            guard let file = try? await scratch.repo.status().work.first(where: { $0.path == path }) else { return false }
            return (try? await scratch.repo.discard([file])) == nil
        }
        try scratch.write("sub/lib.txt", "edited\n")
        expect(await refuses("sub") && scratch.read("sub/lib.txt") == "edited\n", "a submodule is left alone")
        try FileManager.default.removeItem(at: scratch.url.appendingPathComponent("thing"))
        try scratch.write("thing/new.txt", "mine\n")
        expect(await refuses("thing") && scratch.read("thing/new.txt") == "mine\n", "a folder in the way")
        try FileManager.default.removeItem(at: scratch.url.appendingPathComponent("d"))
        try scratch.write("d", "mine\n")
        expect(await refuses("d/a.txt") && scratch.read("d") == "mine\n", "a file in the way")
        try scratch.write("note", "n\n")
        let undo = try await scratch.repo.discard([ChangedFile(path: "note", status: .added, side: .work, isUntracked: true)])
        try scratch.write("note/later.txt", "later\n")
        expect((try? await undo()) == nil && scratch.read("note/later.txt") == "later\n", "undo won't replace a folder")
    }

    await check("a discard that fails leaves everything, and two quick ones undo") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", lines(1...4) + lines(1...4))
        try scratch.write("b.big", "1\n")
        try scratch.commit("Start")
        let edited = lines(1...4, changing: [2: "x"]) + lines(1...4, changing: [2: "x"])
        try scratch.write("a.txt", edited)
        let window = session(in: scratch)
        await window.settle()
        window.perform(.discardFile)
        window.perform(.discardFile)
        await window.settle()
        expect(window.status?.isClean == true, "discarded")
        window.perform(.undoLast)
        await window.settle()
        expect(scratch.read("a.txt") == edited, "the first one's undo survived")
        window.perform(.undoChange)
        window.perform(.undoChange)
        await window.settle()
        window.perform(.undoLast)
        await window.settle()
        expect(scratch.read("a.txt") == edited, "one change at a time too")
        window.stop()
        try scratch.write("b.big", "2\n")
        try scratch.write("u.txt", "u\n")
        try scratch.write(".git/info/attributes", "*.big filter=bad\n")
        try scratch.sh("config", "filter.bad.smudge", "false")
        try scratch.sh("config", "filter.bad.clean", "cat")
        try scratch.sh("config", "filter.bad.required", "true")
        let work = try await scratch.repo.status().work
        expect((try? await scratch.repo.discard(work)) == nil, "the filter fails")
        expect(scratch.read("b.big") == "2\n" && scratch.read("u.txt") == "u\n" && scratch.read("a.txt") == edited, "all still here")
    }

    await check("conflicts, detached heads and other branches are left alone") {
        let origin = try ScratchRepo(bare: true)
        let scratch = try ScratchRepo(clonedFrom: origin)
        defer { [origin, scratch].forEach { $0.remove() } }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        expect(await failure { _ = try await scratch.repo.stash(named: "") } == "Nothing to stash", "nothing to stash")
        try scratch.write("a.txt", "stashed\n")
        _ = try await scratch.repo.stash(named: "s")
        try scratch.write("a.txt", "2\n")
        try scratch.commit("Second")
        _ = await failure { try await scratch.repo.unstash(try await scratch.repo.stashes()[0], keep: false) }
        expect(try await scratch.repo.status().hasConflicts, "conflicted")
        expect(await failure { _ = try await scratch.repo.commit("Oops") } != nil, "won't commit the markers")
        expect(await failure { try await scratch.repo.stageAll() } != nil, "or stage them all")
        try scratch.write("a.txt", "2\n")
        try scratch.sh("add", "a.txt")

        try scratch.sh("checkout", "-q", "HEAD~1")
        expect(await failure { _ = try await scratch.repo.undoLastCommit() } != nil, "the first commit stays on a detached HEAD")
        expect(try scratch.sh("rev-parse", "HEAD").count > 10, "and so does the repo")
        let window = session(in: scratch)
        await window.settle()
        expect(window.isDetached && window.branch == "detached HEAD", window.branch)
        window.perform(.push)
        await window.settle()
        expect(window.toast?.isError == true, "nothing to push")
        expect(try origin.sh("for-each-ref").isEmpty, "nothing pushed")
        window.stop()

        try scratch.sh("switch", "-q", "main")
        try scratch.sh("switch", "-q", "-c", "feature")
        try scratch.write("f.txt", "f\n")
        try scratch.commit("Feature")
        let (_, undo) = try await scratch.repo.undoLastCommit()
        try scratch.sh("switch", "-q", "main")
        expect(await failure { try await undo() } != nil, "undo won't move another branch")
    }

    await check("commits: hooks, merges, pushes and repos inside this one") {
        let origin = try ScratchRepo(bare: true)
        let scratch = try ScratchRepo(clonedFrom: origin)
        defer { [origin, scratch].forEach { $0.remove() } }
        expect(await failure { _ = try await scratch.repo.stash(named: "") }?.contains("first commit") == true, "no stash yet")
        try scratch.write("a.txt", "1\n")
        try scratch.write("skip.txt", "1\n")
        try scratch.write(":colon", "1\n")
        try scratch.write("colon", "1\n")
        try scratch.commit("Start")
        try scratch.write(":colon", "2\n")
        let colon = try await scratch.repo.diff(try await scratch.repo.status().work[0])
        expect(colon.path == ":colon" && colon.changes.count == 1, colon.path)
        try scratch.sh("worktree", "add", "-q", "inner/wt")
        try scratch.sh("update-index", "--skip-worktree", "skip.txt")
        try scratch.write("skip.txt", "mine\n")

        func hook(_ name: String, _ body: String) throws {
            try scratch.write(".git/hooks/\(name)", "#!/bin/sh\n\(body)\n")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scratch.url.appendingPathComponent(".git/hooks/\(name)").path)
        }
        func skips() throws -> Bool { try scratch.sh("ls-files", "-v", "skip.txt").hasPrefix("S") }
        try hook("pre-commit", "exit 1")
        expect(await failure { _ = try await scratch.repo.commit("No") } != nil, "the hook says no")
        expect(try skips(), "skip-worktree kept")
        expect(try await scratch.repo.status().staged.isEmpty, "nothing left staged")
        try hook("pre-commit", "exit 0")
        let undo = try await scratch.repo.commit("Second")
        expect(try scratch.sh("show", "--name-only", "--format=", "HEAD") == ":colon\n", "only what was listed")
        try await undo?()
        expect(try skips(), "kept through undo too")
        let again = try await scratch.repo.commit("Second")
        try hook("pre-push", "echo lint failed >&2; exit 1")
        expect(await failure { try await scratch.repo.push(branch: "main") } == "lint failed", "says why")
        try hook("pre-push", "exit 0")
        try await scratch.repo.push(branch: "main")
        expect(await failure { try await again?() }?.contains("pushed") == true, "no undo once it's pushed")

        try scratch.sh("switch", "-q", "-c", "side", "HEAD~1")
        try scratch.write("s.txt", "s\n")
        try scratch.sh("add", "s.txt")
        try scratch.sh("commit", "-q", "-m", "Side")
        try scratch.sh("merge", "-q", "--no-commit", "main")
        expect(try await scratch.repo.commit("Merge").map { _ in 1 } == nil, "a merge has no undo")
        expect(try scratch.sh("log", "-1", "--format=%P").split(separator: " ").count == 2, "and keeps both parents")
    }

    await check("one change of a deleted file or a link is the whole file") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.write("b.txt", "1\n")
        try scratch.commit("Start")
        for name in ["a.txt", "b.txt"] { try FileManager.default.removeItem(at: scratch.url.appendingPathComponent(name)) }
        try FileManager.default.createSymbolicLink(atPath: scratch.url.appendingPathComponent("b.txt").path, withDestinationPath: "a.txt")
        let window = session(in: scratch)
        await window.settle()
        window.perform(.stageChange)
        await window.settle()
        window.perform(.stageChange)
        await window.settle()
        expect(try scratch.sh("diff", "--cached", "--name-status") == "D\ta.txt\nT\tb.txt\n", try scratch.sh("status", "--short"))
        window.selectedFile = "staged|a.txt"
        await window.settle()
        window.perform(.stageChange)
        await window.settle()
        expect(window.staged.map(\.path) == ["b.txt"] && window.work.first?.status == .deleted, "and back")
        window.stop()
    }

    await check("a second press between the first landing and the screen catching up") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", lines(1...4) + lines(1...4))
        try scratch.commit("Start")
        let edited = lines(1...4, changing: [2: "x"]) + lines(1...4, changing: [2: "x"])
        for command in [DiffCommand.undoChange, .discardFile] {
            try scratch.write("a.txt", edited)
            let window = session(in: scratch)
            await window.settle()
            window.perform(command)
            let other = Task { await window.reload() }
            while window.isBusy { await Task.yield() }
            let left = try await scratch.repo.status().work.count
            expect(window.work.count == left && window.pane.changes.count == left, "\(command): what's shown is what's there")
            await other.value
            window.perform(.undoLast)
            await window.settle()
            expect(scratch.read("a.txt") == edited, "\(command): undo has it all")
            window.stop()
        }
        try scratch.sh("checkout-index", "-f", "a.txt")
        let gone = ChangedFile(path: "a.txt", status: .modified, side: .work)
        expect(await failure { _ = try await scratch.repo.discard([gone]) } != nil, "discarding nothing gives no undo")
        try FileManager.default.removeItem(at: scratch.url.appendingPathComponent("a.txt"))
        try scratch.write("a.txt/new", "n\n")
        _ = try await scratch.repo.discard([ChangedFile(path: "a.txt/new", status: .added, side: .work, isUntracked: true)])
        _ = try await scratch.repo.discard([ChangedFile(path: "a.txt", status: .deleted, side: .work)])
        expect(scratch.read("a.txt") != nil, "no empty folder left in the way")
    }

    await check("merging only takes what you saw, on the branch you're on") {
        let github = DiffGitHub()
        github.details = details()
        let pr = pullRequest()
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .gitHub, pullRequest: pr), github: github)
        await window.settle()
        window.startMerge()
        github.details = details(headCommit: "unseen")
        await window.loadDetails()
        expect(await !window.merge(title: "T") && github.sent.isEmpty, "a new commit stops it")
        window.startMerge()
        github.details = details(decision: .changesRequested, headCommit: "unseen")
        await window.loadDetails()
        expect(await !window.merge(title: "T") && github.sent.isEmpty, "so does a review")
        window.stop()

        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.sh("branch", "other")
        let services = DiffServices(
            client: { github },
            pullRequest: { key, _ in key.hasSuffix(":main") ? pullRequest(branch: "main", number: 1) : key.hasSuffix(":second") ? pullRequest(branch: "second", number: 2) : nil },
            places: { [] }, viewer: { Person(login: "sam") }, didChange: {}, openWindow: { _ in }, openSettings: {}, isDark: { true },
            highlighter: SyntaxHighlighter(nil), openURL: { _ in }
        )
        @MainActor func open() -> DiffSession {
            DiffSession(target: DiffTarget(owner: "acme", repo: "web", branch: "main", source: .checkout(scratch.url)),
                        settings: DiffSettings(UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!), services: services)
        }
        github.answer = { number in details(number: number) }
        let folder = open()
        await folder.settle()
        await folder.loadDetails()
        expect(folder.details?.number == 1, "main's PR")
        try scratch.sh("switch", "-q", "other")
        await folder.settle()
        expect(folder.details == nil, "gone once another branch is out")
        try scratch.sh("switch", "-q", "main")
        await folder.settle()
        github.answer = { number in
            if number == 1 { try await Task.sleep(for: .milliseconds(300)) }
            return details(number: number)
        }
        let slow = Task { await folder.loadDetails() }
        try await Task.sleep(for: .milliseconds(50))
        try scratch.sh("switch", "-q", "-c", "second")
        await folder.settle()
        await slow.value
        await folder.loadDetails()
        expect(folder.details?.number == 2, "a late answer about main is dropped")
        folder.drafts["t"] = "half"
        folder.message = "wip"
        folder.stop()
        let again = open()
        expect(again.drafts["t"] == "half" && again.message == "wip", "drafts outlive the window")
    }

    await check("⌘K stays in its window unless you hold control, and leaving waits for git") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.write("a.txt", "2\n")
        let place = Place(title: "Other", target: DiffTarget(owner: "acme", repo: "api", branch: "other", source: .gitHub), changedFiles: 0)
        var (here, elsewhere): ([String], [String]) = ([], [])
        var services = DiffServices(
            client: { DiffGitHub() }, pullRequest: { _, _ in nil }, places: { [place] }, viewer: { Person(login: "sam") }, didChange: {},
            openWindow: { elsewhere.append($0.branch) }, openSettings: {}, isDark: { true }, highlighter: SyntaxHighlighter(nil), openURL: { _ in }
        )
        services.drafts = DraftStore()
        let window = DiffSession(
            target: DiffTarget(owner: "acme", repo: "web", branch: "main", source: .checkout(scratch.url)),
            settings: DiffSettings(UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!), services: services
        )
        window.onGoTo = { target, _ in here.append(target.branch) }
        await window.settle()
        for key in ["↩", "⌃↩"] {
            window.perform(.goTo)
            expect(window.handle(KeyCombo(key), isTyping: true) && window.overlay == nil, "\(key) runs it")
        }
        expect(here == ["other"] && elsewhere == ["other"], "\(here) \(elsewhere)")
        window.perform(.stageAll)
        await window.settle()
        window.message = "Second"
        window.perform(.commit)
        expect(await window.leave() == nil, "nothing went wrong")
        expect(try await scratch.repo.status().fileCount == 0 && services.drafts.texts.values.isEmpty, "the commit still landed, with no draft left")
        window.enqueue { throw GitFailure("Nope") }
        expect(await window.leave() == "main: Nope", "a failure is passed on")
    }

    check("⌘K groups what's on the same card, whatever repo it's in") {
        func place(_ title: String, _ branch: String, repo: String = "api", _ source: DiffTarget.Source, _ pr: PullRequest? = nil) -> Place {
            Place(title: title, target: DiffTarget(owner: "acme", repo: repo, branch: branch, source: source, pullRequest: pr), changedFiles: 0)
        }
        let places = [
            place("Unrelated", "other", .gitHub),
            place("[WEB-12] Menus API", "menus-api", .gitHub, pullRequest(branch: "menus-api", number: 8)),
            place("web-12-spike", "web-12-spike", .checkout(URL(fileURLWithPath: "/tmp/api-web-12"))),
            place("web-123-later", "web-123-later", .gitHub),
        ]
        @MainActor func window(on branch: String) -> DiffSession {
            DiffSession(
                target: DiffTarget(owner: "acme", repo: "web", branch: branch, source: .gitHub),
                settings: DiffSettings(UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!), services: DiffServices(
                    client: { DiffGitHub() }, pullRequest: { _, _ in nil }, places: { places }, viewer: { Person(login: "sam") }, didChange: {},
                    openWindow: { _ in }, openSettings: {}, isDark: { true }, highlighter: SyntaxHighlighter(nil), openURL: { _ in }
                )
            )
        }
        let session = window(on: "web-12-menus")
        session.perform(.goTo)
        let card = session.menuRows.filter { $0.section == "WEB-12" }
        expect(card.map(\.title) == ["[WEB-12] Menus API", "web-12-spike"], "\(card.map(\.title))")
        expect(card.map(\.detail) == ["api #8", "api-web-12"], "says which PR or folder: \(card.map(\.detail))")
        expect(session.menuRows.map(\.title) == ["[WEB-12] Menus API", "web-12-spike", "Unrelated", "web-123-later"], "first, and only once: \(session.menuRows.map(\.title))")
        let plain = window(on: "tidy")
        plain.perform(.goTo)
        expect(plain.menuRows.count == 4 && plain.menuRows.allSatisfy { $0.section == nil }, "no card, no group")
    }

    await check("a long commit name warns but still commits") {
        func letters(_ count: Int) -> String { String(repeating: "a", count: count) }
        expect(SubjectLength("").warning == nil && SubjectLength(letters(50)).warning == nil, "50 is fine")
        expect(SubjectLength(letters(51)).warning == .long && SubjectLength(letters(72)).warning == .long, "51 to 72 is long")
        expect(SubjectLength(letters(73)).warning == .cutOff, "73 gets cut off")
        expect(SubjectLength(letters(58)).label == "58/50" && SubjectLength(letters(80)).label == "80/72", "counts against the limit passed")
        expect(SubjectLength("\n  Short  \n\n" + letters(90)).count == 5, "only the first line git keeps counts")
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.write("a.txt", "2\n")
        let window = session(in: scratch)
        await window.settle()
        window.message = letters(90)
        window.perform(.commit)
        await window.settle()
        expect(window.history.first?.subject == letters(90), "it still commits")
    }

    await check("one page for uncommitted work, the whole branch and each commit") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Start")
        try scratch.sh("switch", "-q", "-c", "menus")
        try scratch.write("a.txt", "2\n")
        try scratch.write("b.txt", "b\n")
        try scratch.commit("Two\n\nWhy it's two.\nAnd more.")
        try scratch.write("b.txt", "bb\n")
        try scratch.write("c.txt", "c\n")
        try scratch.commit("Three")
        let target = DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .checkout(scratch.url))
        let clean = session(target)
        await clean.settle()
        expect(clean.scope == .everything, "with nothing to commit it opens on the branch")
        clean.stop()
        try scratch.write("b.txt", "bbb\n")
        try scratch.write("a.txt", "3\n")
        let window = session(target)
        await window.settle()
        expect(window.isUncommitted, "with work it opens on that")
        @MainActor func paths() -> [String] { window.pane.files.map(\.path) }
        @MainActor func reading() -> String? { window.pane.current.map { window.pane.files[$0.file].path } }
        window.select(window.work.first { $0.path == "b.txt" }!)
        window.perform(.history)
        await window.settle()
        expect(paths() == ["a.txt", "b.txt", "c.txt"] && reading() == "b.txt", "stays on the file: \(reading() ?? "-")")
        expect(window.everythingTitle == "Entire branch", "no PR")
        window.reached(file: 2)
        expect(reading() == "c.txt", "scrolling moves the list along")
        window.perform(.history)
        await window.settle()
        expect(window.isUncommitted, "the same key goes back to current")
        for command in [DiffCommand.newerCommit, .olderCommit] {
            window.look(at: .everything)
            await window.settle()
            window.perform(command)
            await window.settle()
            expect(window.pickedCommit?.subject == "Three", "either way in starts at the latest")
        }
        window.perform(.newerCommit)
        expect(window.pickedCommit?.subject == "Three", "with nothing newer")
        expect(window.position(of: window.pickedCommit!)! == (2, 2) && paths() == ["b.txt", "c.txt"], "2 of 2")
        window.perform(.olderCommit)
        await window.settle()
        expect(window.pickedCommit?.subject == "Two" && window.pickedCommit?.body == "Why it's two.\nAnd more.", "the whole message: \(window.pickedCommit?.body ?? "-")")
        window.perform(.newerCommit)
        await window.settle()
        window.perform(.changes)
        await window.settle()
        expect(window.isUncommitted && window.file?.path == "b.txt", "on the same file")
        for subject in ["Three", "Two", "Start", "Start"] {
            window.perform(.olderCommit)
            await window.settle()
            expect(window.pickedCommit?.subject == subject, "back to \(subject)")
        }

        _ = window.handle(KeyCombo("3"))
        expect(window.menuRows.map(\.title) == ["Uncommitted", "Entire branch", "Three", "Two", "Start"], "\(window.menuRows.map(\.title))")
        expect(window.menu.index == 4, "opens on what's showing")
        expect(window.handle(KeyCombo("3"), isTyping: true) && window.overlay == nil, "the same key closes it")
        window.perform(.scopes)
        window.menu.query = "tw"
        expect(!window.handle(KeyCombo("2"), isTyping: true), "typing a number searches")
        window.menu.index = 0
        expect(window.handle(KeyCombo("↩"), isTyping: true) && window.pickedCommit?.subject == "Two", "finds a commit")
        window.perform(.scopes)
        expect(window.handle(KeyCombo("1"), isTyping: true) && window.isUncommitted && window.overlay == nil, "1 picks from inside it")
        window.look(at: .everything)
        window.perform(.scopes)
        expect(window.handle(KeyCombo("2"), isTyping: true) && window.scope == .everything, "2 picks in there, and never flips")
        window.perform(.goTo)
        window.menu.query = "three"
        expect(window.menuRows.map(\.title) == ["Three"], "⌘K finds commits too")
        window.overlay = nil
        window.look(at: .commit(window.ownCommits[0].id))
        await window.settle()
        window.perform(.reset)
        await window.settle()
        expect(window.scope == .everything, "a commit that's gone falls back to the branch")
        window.stop()
    }

    await check("reviewers are kept per repo, and only an open PR shows its buttons") {
        let github = DiffGitHub()
        github.details = details(draft: true)
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .gitHub), github: github, pr: pullRequest())
        expect(!window.canAskReviewers && !window.canMarkReady, "nothing before the PR is here")
        await window.loadDetails()
        expect(window.canAskReviewers && window.canMarkReady, "a draft shows both")
        expect(window.pickedReviewers.isEmpty && window.reviewersToAsk.isEmpty, "nobody by default")
        window.askReviewers()
        _ = window.handle(KeyCombo("⇧⌘R"))
        await window.loadReviewers()
        expect(github.sent.isEmpty && window.overlay == .reviewers, "opening it asks nobody")
        expect(window.reviewerRows.map(\.name) == ["Team", "luke", "dana"], "teams first, never the author: \(window.reviewerRows.map(\.name))")
        _ = window.handle(KeyCombo("↩"), isTyping: true)
        window.menu.query = "LUK"
        _ = window.handle(KeyCombo("↩"), isTyping: true)
        window.menu.query = ""
        expect(window.pickedReviewers.map(\.id) == ["T1", "U2"] && window.reviewerRows.map(\.name) == ["Team", "luke", "dana"], "ticked, and the list holds still")
        github.details = PullRequestDetails(
            id: "PR7", number: 7, title: "Event menus", body: "", url: github.details!.url, createdAt: base, author: Person(login: "sam"), base: "main", head: "menus",
            headCommit: "abc", reviewers: [Reviewer(person: Person(login: "Team"), verdict: .waiting, id: "T1"), Reviewer(person: Person(login: "luke"), verdict: .approved, id: "U2")]
        )
        _ = window.handle(KeyCombo("⌘↩"), isTyping: true)
        _ = window.handle(KeyCombo("⌘↩"), isTyping: true)
        try await Task.sleep(for: .milliseconds(200))
        expect(github.sent == ["ask T1,U2 on PR7"] && window.overlay == nil, "\(github.sent)")
        expect(window.reviewersToAsk.isEmpty && window.canAskReviewers && !window.canMarkReady, "nobody twice, and no draft button once it's ready")
        window.settings.toggle(ReviewerChoice(id: "U9", name: "luke"), in: "sam/switchboard")
        expect(window.pickedReviewers.count == 2, "another repo has its own")
        github.details = details(state: .merged)
        await window.loadDetails()
        window.perform(.reviewers)
        expect(!window.canAskReviewers && window.overlay == nil, "gone once it's merged")

        github.details = details(draft: true)
        await window.loadDetails()
        github.refuses = true
        window.markReady()
        try await Task.sleep(for: .milliseconds(100))
        expect(window.canMarkReady && window.toast?.isError == true, "still a draft if GitHub says no")
        github.refuses = false
        window.markReady()
        window.markReady()
        try await Task.sleep(for: .milliseconds(100))
        expect(github.sent == ["ask T1,U2 on PR7", "ready PR7"] && !window.canMarkReady, "ready, and a double press sends it once: \(github.sent)")

        let defaults = UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!
        DiffSettings(defaults).toggle(ReviewerChoice(id: "U2", name: "luke"), in: "sam/switchboard")
        expect(DiffSettings(defaults).reviewers["sam/switchboard"]?.map(\.name) == ["luke"], "kept between launches")
    }

    @MainActor func reviewing(_ github: DiffGitHub, author: String = "dana") async -> DiffSession {
        github.details = details(author: author)
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .gitHub), github: github, pr: pullRequest(author: author))
        await window.loadDetails()
        return window
    }

    await check("⌘R opens the review and closes it, keeping what you wrote") {
        let github = DiffGitHub()
        let window = await reviewing(github)
        expect(window.handle(KeyCombo("⌘R")) && window.overlay == .review, "opens")
        window.reviewText = "Nice"
        expect(window.handle(KeyCombo("⌘R"), isTyping: true) && window.overlay == nil, "closes")
        expect(window.reviewText == "Nice" && github.sent.isEmpty, "kept, and not sent")
    }

    await check("approving needs no words, and a double press sends one") {
        let github = DiffGitHub()
        let window = await reviewing(github)
        window.perform(.review)
        window.submitReview(.approve)
        window.submitReview(.approve)
        try await Task.sleep(for: .milliseconds(100))
        expect(github.sent == ["APPROVE PR7 at abc: "] && window.overlay == nil, "\(github.sent)")
    }

    await check("asking for changes or commenting needs words") {
        let github = DiffGitHub()
        let window = await reviewing(github)
        window.perform(.review)
        window.reviewText = " \n"
        expect(!window.canSubmitReview(.requestChanges) && !window.canSubmitReview(.comment), "blank")
        window.submitReview(.requestChanges)
        window.reviewText = "Add a test"
        window.submitReview(.requestChanges)
        try await Task.sleep(for: .milliseconds(100))
        expect(github.sent == ["REQUEST_CHANGES PR7 at abc: Add a test"] && window.reviewText.isEmpty, "\(github.sent)")
    }

    await check("your own PR only takes a comment") {
        let github = DiffGitHub()
        let window = await reviewing(github, author: "sam")
        window.perform(.review)
        window.reviewText = "Note to self"
        expect(!window.canSubmitReview(.approve) && !window.canSubmitReview(.requestChanges), "GitHub refuses these")
        window.submitReview(.approve)
        window.submitReview(.comment)
        try await Task.sleep(for: .milliseconds(100))
        expect(github.sent == ["COMMENT PR7 at abc: Note to self"], "\(github.sent)")
    }

    await check("a review GitHub refuses stays open with its words") {
        let github = DiffGitHub()
        let window = await reviewing(github)
        window.perform(.review)
        window.reviewText = "Looks good"
        github.refuses = true
        window.submitReview(.approve)
        try await Task.sleep(for: .milliseconds(100))
        expect(window.overlay == .review && window.reviewText == "Looks good" && window.toast?.isError == true, "kept")
    }

    await check("a review is of the commit you opened it on") {
        let github = DiffGitHub()
        let window = await reviewing(github)
        window.perform(.review)
        github.details = details(headCommit: "def", author: "dana")
        await window.loadDetails()
        window.submitReview(.approve)
        try await Task.sleep(for: .milliseconds(100))
        expect(github.sent == ["APPROVE PR7 at abc: "], "\(github.sent)")
    }

    await check("a merged PR can't be reviewed") {
        let github = DiffGitHub()
        let window = await reviewing(github)
        github.details = details(state: .merged, author: "dana")
        await window.loadDetails()
        window.perform(.review)
        expect(!window.canReview && window.overlay == nil, "closed")
    }

    await check("⌘+ and ⌘- change the code size, with or without shift, even while typing") {
        let window = await reviewing(DiffGitHub())
        let start = window.settings.codeSize
        expect(window.handle(KeyCombo("⌘+")) && window.settings.codeSize == start + 1, "bigger")
        expect(window.handle(KeyCombo("⌘="), isTyping: true) && window.settings.codeSize == start + 2, "no shift needed")
        expect(window.handle(KeyCombo("⌘-")) && window.settings.codeSize == start + 1, "smaller")
    }

    check("double-clicking the top bar fills the screen unless your Mac says otherwise") {
        expect(TitleBarDoubleClick(setting: nil) == .fill, "never set")
        expect(TitleBarDoubleClick(setting: "Maximize") == .fill, "zoom")
        expect(TitleBarDoubleClick(setting: "Fill") == .fill, "fill")
    }

    check("double-clicking the top bar minimizes or does nothing when your Mac is set to") {
        expect(TitleBarDoubleClick(setting: "Minimize") == .minimize, "minimize")
        expect(TitleBarDoubleClick(setting: "None") == .nothing, "nothing")
    }

    await check("⌘= does what you gave it, once you have") {
        let window = await reviewing(DiffGitHub())
        let start = window.settings.codeSize
        window.settings.setShortcut(KeyCombo("⌘="), for: .goTo)
        expect(window.handle(KeyCombo("⌘=")) && window.overlay == .goTo && window.settings.codeSize == start, "yours wins")
    }

    check("code size stops at both ends and is kept between launches") {
        let defaults = UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!
        let settings = DiffSettings(defaults)
        for _ in 0..<50 { settings.changeCodeSize(by: 1) }
        expect(settings.codeSize == AppConfig.Diff.codeSizes.upperBound, "\(settings.codeSize)")
        expect(DiffSettings(defaults).codeSize == settings.codeSize, "kept")
        for _ in 0..<50 { settings.changeCodeSize(by: -1) }
        expect(settings.codeSize == AppConfig.Diff.codeSizes.lowerBound, "\(settings.codeSize)")
    }

    check("code size changes the code and its rows, and nothing around it") {
        let (small, big) = (CodeStyle(theme: .walnut, typography: Typography(preset: .all[0], size: .regular), families: [], codeSize: 13.5), CodeStyle(theme: .walnut, typography: Typography(preset: .all[0], size: .regular), families: [], codeSize: 20))
        expect(big.font.pointSize > small.font.pointSize && big.lineHeight > small.lineHeight, "code")
        expect(big.numberFont == small.numberFont && big.labelFont == small.labelFont, "the rest")
    }

    @MainActor func codeView() -> (view: CodeScrollView, resize: (CGFloat) -> Void) {
        let body = (1...200).map { " line \($0)" }.joined(separator: "\n")
        let files = DiffParser.parse(Data("diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1,201 +1,201 @@\n\(body)\n-a\n+b\n".utf8))
        var content = CodeContent()
        (content.key, content.files, content.rows) = ("x", files, DiffLayout().rows(for: files))
        func style(_ size: CGFloat) -> CodeStyle { CodeStyle(theme: .walnut, typography: Typography(preset: .standard, size: .regular), families: [], codeSize: size) }
        let view = CodeScrollView(style: style(13.5))
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        view.layoutSubtreeIfNeeded()
        view.show(content, style: style(13.5), reveal: nil)
        return (view, { view.show(content, style: style($0), reveal: nil) })
    }

    await check("a refresh while a whole file is on its way doesn't ask for it again") {
        let github = longFile()
        github.isSlow = true
        let window = await reviewing(github)
        while github.asked.isEmpty { await Task.yield() }
        window.showPane()
        await window.settle()
        expect(github.asked.count == 1 && window.pane.files.first?.isWhole == true, "\(github.asked)")
        window.stop()
    }

    await check("⌘F finds in the open file, and goes round with return and ⌘G") {
        let window = await reviewing(longFile())
        await window.settle()
        expect(window.handle(KeyCombo("⌘F")) && window.find != nil, "opens")
        window.isTypingFind = true
        window.search(for: "LINE 3")
        await window.settle()
        expect(window.find?.matches.count == 11 && window.find?.index == 0, "\(String(describing: window.find))")
        expect(window.pane.reveal?.place == .match(window.find!.matches[0]), "goes to it")
        expect(window.handle(KeyCombo("↩"), isTyping: true) && window.find?.index == 1, "return")
        expect(window.handle(KeyCombo("⇧↩"), isTyping: true) && window.find?.index == 0, "shift return")
        expect(window.handle(KeyCombo("⇧⌘G")) && window.find?.index == 10, "back round to the last")
        expect(window.handle(KeyCombo("⌘G")) && window.find?.index == 0, "and on to the first")
        window.stop()
    }

    await check("finding opens the fold a match is hidden in") {
        let window = await reviewing(longFile())
        await window.settle()
        window.perform(.wholeFile)
        await window.settle()
        let rows = window.pane.rows.count
        window.perform(.find)
        window.search(for: "line 5")
        await window.settle()
        expect(rows < 20 && window.pane.rows.count > rows && window.find?.matches.count == 1, "\(rows) then \(window.pane.rows.count)")
        window.stop()
    }

    await check("escape closes find, and nothing found stays put") {
        let window = await reviewing(longFile())
        await window.settle()
        window.perform(.find)
        let reveal = window.pane.reveal
        window.search(for: "nowhere")
        await window.settle()
        expect(window.find?.matches.isEmpty == true && window.find?.index == nil && window.pane.reveal == reveal, "nothing found")
        window.perform(.nextMatch)
        expect(window.find?.index == nil, "nothing to step to")
        expect(window.handle(nil, isEscape: true) && window.find == nil, "closed")
        window.stop()
    }

    await check("find follows you to the next file, and to edits, without moving you") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        for name in ["a", "b"] { try scratch.write("\(name).txt", lines(1...20)) }
        try scratch.commit("Start")
        for name in ["a", "b"] { try scratch.write("\(name).txt", lines(1...20, changing: [3: "fox", 15: name == "a" ? "fox" : "y"])) }
        let window = session(in: scratch)
        await window.settle()
        window.perform(.find)
        window.search(for: "fox")
        await window.settle()
        expect(window.find?.matches.count == 2 && window.find?.index == 0, "first file")
        window.perform(.nextFile)
        await window.settle()
        expect(window.find?.matches.count == 1 && window.find?.index == nil, "second file")
        expect(window.pane.reveal?.place == .change(ChangeRef(file: 0, change: 0)), "on its first change")
        window.perform(.nextMatch)
        expect(window.find?.index == 0, "then steps in")
        try scratch.write("b.txt", lines(1...20, changing: [1: "fox", 3: "fox", 15: "y"]))
        await window.settle()
        expect(window.find?.matches.count == 2 && window.find?.index == 1, "still on the same one: \(String(describing: window.find?.index))")
        window.stop()
    }

    @MainActor func mouse(_ type: NSEvent.EventType, _ x: CGFloat, row: Int, on view: CodeScrollView, clicks: Int = 1) -> NSEvent {
        let point = view.canvas.convert(CGPoint(x: x, y: CGFloat(row) * 22 + 11), to: nil)
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    check("dragging over a change highlights it and doesn't scroll away") {
        let (view, _) = codeView()
        view.contentView.scroll(to: CGPoint(x: 0, y: 22 * 180))
        var picked: [ChangeRef] = []
        view.canvas.actions.select = { picked.append($0) }
        view.canvas.mouseDown(with: mouse(.leftMouseDown, 72, row: 19, on: view))
        view.canvas.mouseDragged(with: mouse(.leftMouseDragged, 300, row: 21, on: view))
        view.canvas.mouseUp(with: mouse(.leftMouseUp, 300, row: 21, on: view))
        expect(view.canvas.selectedText == "line 200\na\nb" && picked.isEmpty, "\(view.canvas.selectedText ?? "nil") \(picked)")
        view.canvas.mouseDown(with: mouse(.leftMouseDown, 200, row: 20, on: view))
        view.canvas.mouseUp(with: mouse(.leftMouseUp, 200, row: 20, on: view))
        expect(picked == [ChangeRef(file: 0, change: 0)], "a click still picks it")
    }

    await check("⌘F looks for what's highlighted, starting from there") {
        let window = await reviewing(longFile())
        await window.settle()
        let (view, _) = codeView()
        window.reader.canvas = view.canvas
        view.canvas.mouseDown(with: mouse(.leftMouseDown, 75, row: 4, on: view, clicks: 2))
        expect(view.canvas.selectedText == "line", "\(view.canvas.selectedText ?? "nil")")
        window.perform(.find)
        await window.settle()
        expect(window.find?.query == "line" && window.find?.index == 4, "\(String(describing: window.find?.index))")
        window.stop()
    }

    check("a match far along a long line is brought into view") {
        let long = String(repeating: "x", count: 400) + "needle"
        let files = DiffParser.parse(Data("diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1,1 +1,2 @@\n a\n+\(long)\n".utf8))
        let style = CodeStyle(theme: .walnut, typography: Typography(preset: .standard, size: .regular), families: [])
        let view = CodeScrollView(style: style)
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        view.layoutSubtreeIfNeeded()
        var content = CodeContent()
        (content.key, content.files, content.rows, content.find) = ("x", files, DiffLayout().rows(for: files), "needle")
        view.show(content, style: style, reveal: nil)
        let match = FindMatch(file: 0, isOld: false, line: 2, range: 400..<406)
        guard let frame = view.canvas.frame(of: match) else { return expect(false, "no frame") }
        view.show(content, style: style, reveal: DiffPaneModel.Reveal(place: .match(match), id: 1))
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let visible = view.contentView.bounds
        expect(frame.minX > 800 && visible.minX + AppConfig.Diff.gutterWidth <= frame.minX && visible.maxX >= frame.maxX, "\(frame) in \(visible)")
    }

    check("changing the code size keeps the line you were reading at the top") {
        let (view, resize) = codeView()
        view.contentView.scroll(to: CGPoint(x: 0, y: 22 * 50))
        resize(20.5)
        expect(view.canvas.spot(at: view.contentView.bounds.minY + 1)?.row == 50, "\(view.contentView.bounds.minY)")
    }

    check("changing the code size at the top of a file stays at the top") {
        let (view, resize) = codeView()
        resize(20.5)
        expect(view.contentView.bounds.minY == 0, "\(view.contentView.bounds.minY)")
    }

    await check("comments: a failed diff says so, and pins follow their line") {
        let github = DiffGitHub()
        let note = Comment(id: "c", author: Person(login: "dana"), body: "Hm", date: base)
        let thread = CommentThread(id: "t", path: "x", line: 40, snippet: "b", comments: [note])
        github.details = details(threads: [thread])
        github.diffFails = true
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "menus", source: .gitHub, pullRequest: pullRequest()), github: github)
        await window.settle()
        window.showInDiff(thread)
        await window.settle()
        expect(window.pane.failure != nil && window.pane.files.isEmpty, "says why it's empty")
        github.diffFails = false
        window.showInDiff(thread)
        await window.settle()
        expect(window.pane.failure == nil && window.pane.reveal?.place == .file(0), "\(String(describing: window.pane.reveal))")
        expect(window.line(of: thread) == 1, "found by its text")
        expect(window.line(of: CommentThread(id: "u", path: "x", line: 1, snippet: "gone", comments: [note])) == nil, "no pin on the wrong line")
        window.stop()
    }

    await check("forks, two clones on main, and an old PR from main") {
        let (one, two) = (URL(fileURLWithPath: "/tmp/one"), URL(fileURLWithPath: "/tmp/two"))
        let mine = pullRequest(fork: "sam/web")
        let stranger = pullRequest(author: "eve", branch: "patch-1", fork: "eve/web", number: 8)
        let theirMain = pullRequest(author: "eve", branch: "main", fork: "eve/web", number: 9)
        final class Fake: GitHubClient, @unchecked Sendable {
            let board: Board
            init(_ board: Board) { self.board = board }
            func fetchBoard() async throws -> Board { board }
            func fetchRepos() async throws -> RepoCatalog { .empty }
        }
        let fake = Fake(Board(viewer: "sam", mine: [mine], reviews: [stranger, theirMain], closedHeads: ["acme/web:main"]))
        let state = AppState(
            connect: { fake }, defaults: UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!,
            tagStore: TagStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            scanCheckouts: { _ in [
                Checkout(directory: one, owner: "acme", repo: "web", branch: "main", isDefaultBranch: true, changedFiles: 1),
                Checkout(directory: two, owner: "acme", repo: "web", branch: "main", isDefaultBranch: true, changedFiles: 1),
                Checkout(directory: URL(fileURLWithPath: "/tmp/p"), owner: "acme", repo: "web", branch: "patch-1"),
                Checkout(directory: URL(fileURLWithPath: "/tmp/f"), owner: "sam", repo: "web", branch: "menus"),
            ] }
        )
        state.activityWindow = .all
        await state.refresh()
        expect(state.target(for: .pullRequest(stranger)).source == .gitHub, "their patch-1 isn't yours")
        expect(state.target(for: .pullRequest(mine)).folder?.path == "/tmp/f", "your fork's clone has your PR")
        let mains = state.visible(in: .inProgress).filter { $0.title == "main" }
        expect(Set(mains.map(\.id)).count == 2, "each edited main has a card: \(mains.map(\.id))")
        expect(Set(mains.compactMap { state.target(for: $0).folder?.path }) == ["/tmp/one", "/tmp/two"], "each opens its own")
        let folder = state.diffSession(for: DiffTarget(owner: "acme", repo: "web", branch: "main", source: .checkout(one), isDefaultBranch: true))
        expect(folder.pullRequest == nil, "their main's PR isn't about yours")
    }

    check("which PRs build on each other, and what holds one up") {
        func link(_ number: Int, _ head: String, _ base: String) -> StackLink { StackLink(number: number, head: head, base: base) }
        let row = [link(3, "c", "b"), link(1, "a", "main"), link(2, "b", "a"), link(9, "z", "main")]
        expect(StackLink.chain(through: 2, in: row).map(\.number) == [1, 2, 3], "bottom first")
        expect(StackLink.chain(through: 9, in: row).map(\.number) == [9], "on its own")
        expect(StackLink.chain(through: 1, in: row + [link(4, "d", "b")]).map(\.number) == [1, 2], "stops where it forks")
        expect(StackLink.chain(through: 1, in: [link(1, "a", "b"), link(2, "b", "a")]).count == 2, "a circle ends")
        expect(layer(1, draft: true).blocker == "#1 is still a draft", "GitHub calls a draft clean")
        expect(layer(1, mergeState: "BLOCKED", decision: .reviewRequired).standing == .unreviewed, "no review yet")
        expect(layer(1, mergeState: "BLOCKED", decision: .approved, checks: .failing).standing == .failing, "CI")
        expect(layer(1, mergeState: "UNSTABLE", checks: .failing).standing == .ready, "a check that isn't required")
        expect(layer(1, state: .merged, mergeState: "UNKNOWN").blocker == nil, "merged is done")
    }

    await check("a stack: tie it, move in it, and merge as much as you like") {
        let github = DiffGitHub()
        (github.details, github.stack) = (details(), PullRequestStack(number: nil, base: "main", layers: [layer(6, stacked: false), layer(7, stacked: false)]))
        let window = session(DiffTarget(owner: "acme", repo: "web", branch: "b7", source: .gitHub), github: github, pr: pullRequest(branch: "b7"))
        await window.settle()
        await window.loadDetails()
        await window.loadStack()
        @MainActor func finish() async throws { while window.isBusy { try await Task.sleep(for: .milliseconds(5)) } }
        expect(!window.isStacked && window.landing.isEmpty, "only a chain so far")
        window.makeStack()
        window.makeStack()
        try await finish()
        expect(github.sent == ["stack [6, 7]"], "made once: \(github.sent)")

        github.stack = PullRequestStack(number: 3, base: "main", layers: [layer(5, state: .merged), layer(6), layer(7), layer(8, draft: true), layer(9, stacked: false)])
        await window.loadStack()
        expect(window.isStacked && window.stackPosition?.index == 3, "in it now")
        expect(window.landing.map(\.number) == [6, 7] && window.landingBlocker == nil, "this one and what's under it")
        window.makeStack()
        try await finish()
        expect(github.sent.last == "add [9] to 3", "adds only the new one")
        github.sent = []

        window.startStackMerge(upTo: 8)
        expect(!window.isConfirmingMerge && window.landingBlocker == "#8 is still a draft", "a draft in the way stops it")
        window.mergeUpTo = nil
        window.mergeStack()
        expect(!window.isBusy && github.sent.isEmpty, "nothing without a yes")
        window.startStackMerge()
        github.stack = PullRequestStack(number: 3, base: "main", layers: [layer(6, head: "unseen"), layer(7)])
        window.mergeStack()
        try await finish()
        expect(github.sent.isEmpty && !window.isConfirmingMerge && window.toast != nil, "a push you haven't seen stops it")
        window.startStackMerge()
        window.mergeStack()
        window.mergeStack()
        try await finish()
        expect(github.sent == ["merge up to 7 at h"], "once, at the commit you saw: \(github.sent)")
        github.sent = []
        window.startStackMerge(upTo: 6)
        window.mergeStack()
        try await finish()
        expect(github.sent == ["merge up to 6 at unseen"], "or part of it: \(github.sent)")

        var went: [String] = []
        window.onGoTo = { target, stack in went.append("\(target.branch) \(stack?.number ?? 0)") }
        window.overlay = .pullRequest
        expect(window.handle(KeyCombo("["), isTyping: false) && went == ["b6 3"], "[ goes down: \(went)")
        _ = window.handle(KeyCombo("]"), isTyping: false)
        expect(went.count == 1, "nothing above the top")
        expect(!window.handle(KeyCombo("["), isTyping: true) && went.count == 1, "just a letter while you type")
        window.overlay = nil
        window.perform(.goTo)
        expect(window.menuRows.first?.section == "This stack", "⌘K has it first: \(window.menuRows.first?.title ?? "-")")
        window.stop()
    }

    check("Markdown: tables, callouts, folds, HTML and pictures") {
        func blocks(_ text: String) -> [MarkdownBlock] { MarkdownBlock.parse(text) }
        expect(blocks("| A | B |\n|---|:-:|\n| `a|b` | c \\| d |\n| one |\n\nafter") == [.table([["A", "B"], ["`a|b`", "c | d"], ["one", ""]]), .paragraph("after")], "\(blocks("| A | B |\n|---|:-:|\n| `a|b` | c \\| d |\n| one |"))")
        expect(blocks("a | b\nnot a table") == [.paragraph("a | b\nnot a table")], "a bar alone")
        expect(blocks("> [!WARNING]\n> Look\n> - out") == [.callout(.warning, [.paragraph("Look"), .item("out", marker: "•", depth: 0)])], "callout")
        expect(blocks("<details>\n<summary>More</summary>\n\n<details><summary>In</summary>x</details>\n</details>\nend")
            == [.details("More", [.details("In", [.paragraph("x")])]), .paragraph("end")], "folds: \(blocks("<details>\n<summary>More</summary>\n\n<details><summary>In</summary>x</details>\n</details>\nend"))")
        expect(blocks("- one\n  still\n\nnew") == [.item("one\nstill", marker: "•", depth: 0), .paragraph("new")], "an item over two lines")
        expect(blocks("<p align=\"center\">\n<b>Hi</b><br>`<b>`\n</p>") == [.paragraph("**Hi**\n`<b>`")], "\(blocks("<p align=\"center\">\n<b>Hi</b><br>`<b>`\n</p>"))")
        expect(blocks("<details>\nnever closed") == [.details("Details", [.paragraph("never closed")])], "one left open")
        let picture = "https://github.com/user-attachments/assets/1"
        expect(MarkdownPiece.split("a ![x](\(picture)) b `![no](y)`") == [.text("a"), .image(alt: "x", source: picture, link: nil), .text("b `![no](y)`")], "pictures")
        let links = ImageLinks("![x](\(picture))", html: "<img class=\"emoji\" src=\"https://e\"><img alt=\"x\" src=\"https://private-user-images.githubusercontent.com/1?a=1&amp;b=2\">")
        expect(links.url(for: picture)?.absoluteString == "https://private-user-images.githubusercontent.com/1?a=1&b=2", "the signed address")
        expect(links.url(for: "https://tracker.example/x.png") == nil && links.url(for: "https://evilgithubusercontent.com/x") == nil, "never a stranger's server")
        expect(TableLayout.fit([40, 500, 60], in: 300) == [40, 200, 60], "short columns keep their width")
    }

    check("emoji names turn into emoji, and :shipit: into its picture") {
        expect(EmojiPiece.split("Go :shipit: now :sob:") == [.text("Go "), .picture("shipit"), .text(" now 😭")], "\(EmojiPiece.split("Go :shipit: now :sob:"))")
        expect(EmojiPiece.url(for: "shipit")?.absoluteString == "https://github.githubassets.com/images/icons/emoji/shipit.png", "from GitHub")
        expect(EmojiPiece.split(":+1::heart:!") == [.text("👍❤️!")], "side by side")
    }

    check("emoji names stay as typed wherever GitHub leaves them") {
        for text in ["at 10:30:45", "a:100:b", "(:sob:)", ":nope:", ":SOB:", ": sob :", "::", ":"] {
            expect(EmojiPiece.split(text) == [.text(text)], "\(text): \(EmojiPiece.split(text))")
        }
        expect(EmojiPiece.split(":nope: :sob:") == [.text(":nope: 😭")], "one unknown doesn't stop the next")
    }

    check("emoji names in code and web addresses are left alone") {
        let text = "`:sob:` https://a.b/:sob: **:sob:**"
        let styled = try AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        let shown = EmojiPiece.split(styled).map { if case .text(let text) = $0 { String(text.characters) } else { "?" } }.joined()
        expect(shown == ":sob: https://a.b/:sob: 😭", shown)
    }

    check("what GitHub says about a stack, and why it says no") {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let json = #"""
        {"repository":{"p5":{"id":"P","number":5,"title":"T","url":"https://github.com/a/b/pull/5","state":"OPEN","isDraft":true,"updatedAt":"2026-12-01T00:00:00Z",
        "headRefName":"x","baseRefName":"main","headRefOid":"h","mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewDecision":null,"author":null,
        "reviewThreads":{"nodes":[{"isResolved":false}]},"commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS"}}}]}}}}
        """#
        let layer = try decoder.decode(LayersData.self, from: Data(json.utf8)).repository?["p5"]?.value?.layer(isStacked: true)
        expect(layer?.standing == .draft && layer?.unresolved == 1 && layer?.checks == .passing, "\(String(describing: layer))")
        func why(_ text: String) -> String? { Refusal.message(in: Data(text.utf8)) }
        expect(why(#"{"message":"Validation Failed","errors":[{"message":"Not a chain"}]}"#) == "Not a chain", "the useful part")
        expect(why(#"{"status":"failed","details":{"message":"Not ready"}}"#) == "Not ready" && why("<html>") == nil, "wherever it is")
    }

    check("what GitHub sends: bots, unsent reviews, and Markdown's odd corners") {
        let json = #"""
        {"repository":{"squashMergeAllowed":true,"mergeCommitAllowed":true,"rebaseMergeAllowed":true,"viewerPermission":"WRITE","pullRequest":{
        "id":"P","number":1,"title":"T","body":"","url":"https://github.com/a/b/pull/1","state":"OPEN","isDraft":false,"createdAt":"2026-12-01T00:00:00Z",
        "headRefOid":"h","baseRefName":"main","headRefName":"x","mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewDecision":null,"author":null,
        "reviewRequests":{"nodes":[{"requestedReviewer":{"login":"copilot","avatarUrl":"https://x.y/a"}},{"requestedReviewer":{}},{"requestedReviewer":{"login":"Team","teamAvatar":"https://x.y/t"}}]},
        "latestOpinionatedReviews":{"nodes":[]},"comments":{"nodes":[]},
        "reviews":{"nodes":[{"id":"r1","body":"mine, unsent","state":"PENDING","createdAt":"2026-12-01T00:00:00Z","author":null},
                            {"id":"r2","body":"sent","state":"COMMENTED","createdAt":"2026-12-01T00:00:00Z","author":null}]},
        "reviewThreads":{"pageInfo":{"hasNextPage":true,"endCursor":"next"},"nodes":[]},"commits":{"totalCount":0,"nodes":[]}}}}
        """#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try decoder.decode(DetailsData.self, from: Data(json.utf8))
        expect(data.details?.reviewers.map(\.person.login) == ["copilot", "Team"], "no ghosts: \(data.details?.reviewers ?? [])")
        expect(data.details?.threads.map(\.id) == ["r2"] && data.nextThreads == "next", "unsent stays private, and there's more to fetch")
        func blocks(_ text: String) -> [MarkdownBlock] { MarkdownBlock.parse(text) }
        expect(blocks("```make test``` fails") == [.paragraph("```make test``` fails")], "inline, not a block")
        expect(blocks("````\n```\nx\n```\n````") == [.code("```\nx\n```")], "a longer fence")
        expect(blocks("~~~\n# x <!-- y -->\n~~~") == [.code("# x <!-- y -->")], "squiggles, and notes inside code")
        expect(blocks("a <!-- b\nc --> d `<!-- e -->`") == [.paragraph("a \nd `<!-- e -->`")] || blocks("a <!-- b\nc --> d `<!-- e -->`") == [.paragraph("a\nd `<!-- e -->`")], "\(blocks("a <!-- b\nc --> d `<!-- e -->`"))")
    }
}

private func failure(_ work: () async throws -> Void) async -> String? {
    do { try await work() } catch { return error.localizedDescription }
    return nil
}
