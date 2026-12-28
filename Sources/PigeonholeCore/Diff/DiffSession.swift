import AppKit
import Observation
import PigeonholeDiff

/// What you've written and not sent yet. Outlives the window it was
/// written in, so closing one, or a send that fails after, loses nothing.
@MainActor
@Observable
final class DraftStore {
    var texts: [String: String] = [:]
}

/// What a diff window needs from the rest of the app.
@MainActor
struct DiffServices {
    var client: () async throws -> GitHubClient
    /// The PR for a branch, once the board knows of one.
    var pullRequest: (_ key: String, _ isDefault: Bool) -> PullRequest?
    var places: () -> [Place]
    /// Where a PR opens: its folder if it's on this Mac, or GitHub.
    var target: (PullRequest) -> DiffTarget = { DiffTarget(owner: $0.owner, repo: $0.repo, branch: $0.branch, source: .gitHub, pullRequest: $0) }
    var viewer: () -> Person
    /// Something here changed what the board shows.
    var didChange: () -> Void
    var openWindow: (DiffTarget) -> Void
    var openSettings: () -> Void
    var isDark: () -> Bool
    var highlighter: SyntaxHighlighter = .shared
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var drafts = DraftStore()
}

public enum DiffOverlay: Equatable { case scope, goTo, stashes, pullRequest, review, reviewers, shortcuts }

/// What a window is looking at. The page is the same for all of them.
public enum DiffScope: Hashable, Sendable {
    case uncommitted
    /// The branch or PR as a whole.
    case everything
    case commit(String)
}

struct DiffToast: Equatable {
    let id = UUID()
    let text: String
    var isError = false
    var canUndo = false
}

/// One diff window: what it's looking at, and everything you can do to it.
/// Git runs one step at a time, in the order you asked.
@MainActor
@Observable
public final class DiffSession: Identifiable {
    public let target: DiffTarget
    public let settings: DiffSettings
    @ObservationIgnored let services: DiffServices
    @ObservationIgnored let repository: Repository?

    // MARK: What's here

    public internal(set) var status: RepoStatus?
    var stashes: [Stash] = []
    var sync = SyncState()
    var history: [Commit] = []
    var details: PullRequestDetails?
    /// The branch `details` is about, since a terminal can switch it.
    @ObservationIgnored private var detailsBranch = ""
    /// Why GitHub's side isn't here, when it isn't.
    var detailsError: String?
    @ObservationIgnored private var mergeCheck: Task<Void, Never>?
    var baseRef: String?
    var mergeBase: String?
    /// What the history was last read at. Staging moves none of it, and
    /// skipping the read is most of what makes staging quick.
    private struct HistoryMark: Equatable {
        let branch: String?, head: String?, refs: String, base: String?
    }
    @ObservationIgnored private var historyMark: HistoryMark?
    /// For checks.
    @ObservationIgnored private(set) var historyReads = 0
    /// Nil until the first look at the repo is done.
    var hasLoaded = false

    // MARK: What you're looking at

    public internal(set) var scope: DiffScope
    var selectedFile: ChangedFile.ID?
    var pane = DiffPaneModel()
    var overlay: DiffOverlay? {
        didSet {
            guard overlay != .pullRequest else { return }
            (isMergeMenuOpen, isConfirmingMerge, replyingTo, mergeUpTo) = (false, false, nil, nil)
        }
    }
    var isSyncOpen = false
    var menu = GoToMenu()
    /// The search box over the code, while it's open.
    var find: CodeFind?
    var isTypingFind = false
    @ObservationIgnored var findTask: Task<Void, Never>?
    @ObservationIgnored let reader = CodeReader()
    var selectedStash: Stash.ID?
    var stashPane = DiffPaneModel()
    @ObservationIgnored var stashTask: Task<Void, Never>?

    // MARK: The comments window

    /// Half-written replies, by the thread or PR they answer.
    var drafts: [String: String] {
        get { services.drafts.texts }
        set { services.drafts.texts = newValue }
    }
    var replyingTo: String?
    var isMergeMenuOpen = false
    var isConfirmingMerge = false
    var mergeTitle = ""
    /// The commit you were looking at when you said to merge.
    @ObservationIgnored var mergeHead = ""
    /// A thread to scroll to when the comments open.
    var focusedThread: String?

    // MARK: The stack

    /// The stack this PR is in, or could be made into.
    var stack: PullRequestStack?
    /// How far up to merge, when that isn't the PR you're on.
    var mergeUpTo: Int?
    var isMergingStack = false
    /// The commits you were looking at when you said to merge.
    @ObservationIgnored var stackHeads: [String] = []
    @ObservationIgnored private var stackTask: Task<Void, Never>?

    /// The commit you were looking at when you started a review, so a push
    /// that lands while you write isn't part of what you approve.
    @ObservationIgnored var reviewHead = ""

    // MARK: Reviewers

    /// Nil until GitHub has said who there is.
    var reviewerChoices: [ReviewerChoice]?
    var reviewersError: String?
    /// Who was picked when the menu opened. They lead the list, and it
    /// holds still while you tick.
    var leadingReviewers: Set<String> = []

    // MARK: What you're writing

    var message = ""
    /// Bumped to pull the cursor into the commit box, or out of it.
    var messageFocus = 0
    var messageShake = 0
    var isWritingMessage = false { didSet { if isWritingMessage { awaitsMessage = false } } }
    /// The commit box should take the cursor as soon as it's back.
    var awaitsMessage = false
    var toast: DiffToast?
    /// How many git or GitHub steps are waiting or running.
    var pending = 0
    var isBusy: Bool { pending > 0 }
    var isFetching = false

    @ObservationIgnored var lastUndo: (() async throws -> Void)?
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var reloading: Task<Void, Never>?
    @ObservationIgnored private var needsReload = false
    @ObservationIgnored private var watcher: RepositoryWatcher?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var toastTimer: Task<Void, Never>?
    @ObservationIgnored var paneTask: Task<Void, Never>?
    @ObservationIgnored var colorTask: Task<Void, Never>?
    /// A file to jump to once the pane has it.
    @ObservationIgnored var wantedPath: String?
    @ObservationIgnored var cachedDiffs: [String: [FileDiff]] = [:]
    /// Which of GitHub's diffs have had their missing lines put back.
    @ObservationIgnored var filledDiffs: Set<String> = []
    /// Lines on their way from GitHub. A refresh meanwhile waits for them
    /// rather than asking again.
    @ObservationIgnored var filling: [String: Task<[String: String], Error>] = [:]
    @ObservationIgnored public var onToggleFullScreen: (() -> Void)?
    /// Shows somewhere else in this same window. Given a stack, it opens on
    /// the PR with that beside it.
    @ObservationIgnored public var onGoTo: ((DiffTarget, PullRequestStack?) -> Void)?

    public nonisolated var id: String { target.id }

    init(target: DiffTarget, settings: DiffSettings, services: DiffServices) {
        self.target = target
        self.settings = settings
        self.services = services
        repository = target.folder.map(Repository.init(directory:))
        scope = target.isEditable ? .uncommitted : .everything
        message = services.drafts.texts["commit " + target.id] ?? ""
    }

    /// The branch that's out right now, which a terminal may have switched.
    public var branch: String { isDetached ? "detached HEAD" : target.isEditable ? status?.branch ?? target.branch : target.branch }

    /// A commit is checked out instead of a branch.
    var isDetached: Bool { target.isEditable && status != nil && status?.branch == nil }

    var pullRequest: PullRequest? {
        if branch == target.branch, let known = target.pullRequest { return known }
        return services.pullRequest(Branch.key(owner: target.owner, repo: target.repo, name: branch), isOnDefaultBranch)
    }

    var viewer: Person { services.viewer() }

    /// The branch this PR goes into, once GitHub has said.
    var mergesInto: String? { pullRequest == nil ? nil : details?.base }

    var isOnDefaultBranch: Bool { baseRef.map { $0.hasSuffix("/" + branch) } ?? target.isDefaultBranch }

    // MARK: - Starting and stopping

    public func start(refreshEvery minutes: Int = AppConfig.Refresh.defaultMinutes) {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            await self?.reload()
            await self?.watch()
            while !Task.isCancelled {
                await self?.checkForUpdates(quietly: true)
                try? await Task.sleep(for: .seconds(minutes * 60))
            }
        }
    }

    public func stop() {
        ticker?.cancel()
        paneTask?.cancel()
        colorTask?.cancel()
        mergeCheck?.cancel()
        stackTask?.cancel()
        services.drafts.texts["commit " + target.id] = message.isEmpty ? nil : message
        toastTimer?.cancel()
        watcher?.stop()
        (ticker, watcher) = (nil, nil)
    }

    /// Stops, but lets a push or commit that's under way finish. Says what
    /// went wrong if it did, since this window no longer can.
    public func leave() async -> String? {
        stop()
        guard isBusy else { return nil }
        let old = toast?.id
        while isBusy { try? await Task.sleep(for: .milliseconds(100)) }
        // Committed after all, so it's no longer a draft.
        if message.isEmpty { services.drafts.texts["commit " + target.id] = nil }
        guard let toast, toast.isError, toast.id != old else { return nil }
        return "\(branch): \(toast.text)"
    }

    private func watch() async {
        guard target.isEditable, let repository, let git = try? await repository.gitFolders() else { return }
        watcher = RepositoryWatcher(folders: [repository.directory] + git) { [weak self] in
            Task { @MainActor in await self?.reload() }
        }
    }

    // MARK: - Reading

    /// Reads everything again. Asked for while one is running, it runs once
    /// more after, so the last thing shown is never stale. Either way this
    /// returns once what's shown is up to date.
    func reload() async {
        needsReload = true
        if let reloading { return await reloading.value }
        let task = Task {
            while needsReload {
                needsReload = false
                await read()
            }
            reloading = nil
        }
        reloading = task
        await task.value
    }

    /// Waits for the files on screen, though not for their colors.
    private func paneToLoad() async {
        while let task = paneTask {
            await task.value
            if task == paneTask { return }
        }
    }

    private func read() async {
        guard let repository else {
            await loadDetails()
            hasLoaded = true
            showPane()
            return
        }
        do {
            let (isEditable, needsDraft) = (target.isEditable, message.isEmpty)
            async let current = isEditable ? repository.status() : nil
            async let kept = isEditable ? repository.stashes() : []
            async let pointers = repository.refs()
            async let merging = needsDraft ? repository.mergeMessage() : nil
            let (fresh, found, refs, draft) = (try await current, try await kept, try await pointers, await merging)
            if let fresh, details != nil, fresh.branch != detailsBranch { forgetDetails() }
            if found != stashes {
                stashes = found
                if overlay == .stashes, stash == nil { select(found.first) }
            }
            let mark = HistoryMark(branch: fresh?.branch, head: fresh?.head, refs: refs, base: details?.base)
            if mark != historyMark {
                try await readHistory(on: fresh?.branch)
                historyMark = mark
            }
            if message.isEmpty, let draft { message = draft }
            if fresh != status {
                let old = status
                status = fresh
                keepSelection(from: old)
                if old != nil, old?.fileCount != fresh?.fileCount || old?.branch != fresh?.branch { services.didChange() }
                if old != nil, old?.branch != fresh?.branch { Task { await loadDetails() } }
            }
            // With nothing to commit, the work itself is worth opening on.
            if !hasLoaded, isUncommitted, status?.isClean == true, !ownCommits.isEmpty { scope = .everything }
            keepScope()
            hasLoaded = true
            showPane()
        } catch {
            hasLoaded = true
            show(error)
        }
    }

    private func readHistory(on current: String?) async throws {
        guard let repository else { return }
        historyReads += 1
        let isEditable = target.isEditable
        let ref = isEditable ? "HEAD" : await repository.reference(for: target.branch)
        async let state = isEditable ? repository.syncState(branch: current) : SyncState()
        let base: String? = if details == nil, let name = isEditable ? current : target.branch {
            await repository.forkRef(of: name)
        } else {
            await repository.baseRef(named: details?.base)
        }
        async let fork = base == nil ? nil : repository.mergeBase(base!, ref)
        async let past = repository.history(of: ref, base: base)
        let (commits, shared, synced) = (try await past, await fork, try await state)
        baseRef = base
        mergeBase = shared
        if commits != history { history = commits }
        if synced != sync { sync = synced }
    }

    func checkForUpdates(quietly: Bool) async {
        guard !isFetching else { return }
        isFetching = true
        defer { isFetching = false }
        async let details: Void = loadDetails()
        if let repository, !target.owner.isEmpty {
            do {
                try await repository.fetch()
                await reload()
            } catch where !quietly {
                show(error)
            } catch {}
        }
        await details
        if !quietly, toast?.isError != true { show("Up to date with GitHub") }
    }

    private func forgetDetails() {
        (details, stack) = (nil, nil)
        mergeCheck?.cancel()
        stackTask?.cancel()
        if overlay == .pullRequest || overlay == .review { overlay = nil }
        (isConfirmingMerge, isMergeMenuOpen) = (false, false)
    }

    /// GitHub works out whether a PR can merge only once someone asks, and
    /// has the answer moments later.
    private func askAgainIfUnsure(_ tries: Int) {
        mergeCheck?.cancel()
        guard tries > 0, let details, details.state == .open,
              details.mergeable == .unknown || details.mergeState == "UNKNOWN" || stack?.layers.contains(where: { $0.standing == .checking }) == true
        else { return }
        mergeCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(AppConfig.Diff.mergeCheckDelay))
            guard !Task.isCancelled else { return }
            await self?.loadDetails(tries: tries - 1)
        }
    }

    func retry() {
        Task {
            await loadDetails()
            showPane()
        }
    }

    func loadDetails(tries: Int = AppConfig.Diff.mergeCheckTries) async {
        guard let pr = pullRequest else { return }
        let asked = branch
        do {
            let fresh = try await services.client().fetchDetails(owner: pr.owner, repo: pr.repo, number: pr.number)
            // The window may be on another branch by the time this lands.
            guard asked == branch, pullRequest.map({ $0.number == pr.number }) ?? true else { return }
            detailsError = nil
            stackTask?.cancel()
            stackTask = Task { [weak self] in
                await self?.loadStack()
                if !Task.isCancelled { self?.askAgainIfUnsure(tries) }
            }
            guard fresh != details else {
                // The same, but its pictures' addresses run out.
                if overlay == .pullRequest { details = fresh }
                if pane.failure != nil { showPane() }
                return
            }
            detailsBranch = asked
            details = fresh
            if case .gitHub = target.source {
                history = fresh.commits
                cachedDiffs["pr"] = nil
                filledDiffs.remove("pr")
                keepScope()
            }
            showPane()
        } catch {
            guard asked == branch, !(error is CancellationError) else { return }
            detailsError = AppState.describe(error)
            if details != nil, overlay == .pullRequest || target.source == .gitHub { show(error) }
        }
    }

    // MARK: - Files

    var staged: [ChangedFile] { status?.staged ?? [] }
    var work: [ChangedFile] { status?.work ?? [] }
    var files: [ChangedFile] { staged + work }
    var file: ChangedFile? { files.first { $0.id == selectedFile } }

    func select(_ file: ChangedFile) {
        guard file.id != selectedFile else { return }
        selectedFile = file.id
        pane.current = nil
        showPane()
    }

    /// When the open file leaves its list, the one that took its place opens,
    /// so staging your way down a list needs no extra keys.
    private func keepSelection(from old: RepoStatus?) {
        guard file == nil else { return }
        let was = old.map { $0.staged + $0.work } ?? []
        guard let gone = was.first(where: { $0.id == selectedFile }) else {
            selectedFile = (work.first ?? staged.first)?.id
            return
        }
        let (before, now) = gone.side == .staged ? (old?.staged ?? [], staged) : (old?.work ?? [], work)
        let index = before.firstIndex(of: gone) ?? 0
        let next = now.isEmpty ? files.first { $0.path == gone.path } ?? files.first : now[min(index, now.count - 1)]
        selectedFile = next?.id
        pane.current = nil
    }

    // MARK: - What you're looking at

    var isUncommitted: Bool { scope == .uncommitted }

    var ownCommits: [Commit] { history.filter(\.isOwn) }

    /// The path you're reading, which a switch tries to stay on.
    private var shownPath: String? {
        if isUncommitted { return file?.path }
        return pane.current.flatMap { pane.files.indices.contains($0.file) ? pane.files[$0.file].path : nil }
    }

    func look(at wanted: DiffScope) {
        guard wanted != .uncommitted || target.isEditable else { return }
        let path = shownPath
        let old = scope
        scope = wanted
        if hasLoaded { keepScope() }
        guard scope != old else { return }
        pane.current = nil
        if isUncommitted {
            if let same = (work + staged).first(where: { $0.path == path }), file?.path != path { selectedFile = same.id }
        } else {
            wantedPath = path
        }
        showPane()
    }

    /// Only ever between commits, starting at the latest. Going back
    /// carries on into the base branch.
    func step(newer: Bool) {
        guard let index = history.firstIndex(where: { $0.id == pickedCommit?.id }) else {
            if let latest = history.first { look(at: .commit(latest.id)) }
            return
        }
        let next = index + (newer ? -1 : 1)
        if history.indices.contains(next) { look(at: .commit(history[next].id)) }
    }

    /// The entire PR, or back to what's uncommitted if that's showing. The
    /// default branch shows its latest commit instead.
    func toggleEverything() {
        look(at: scope == .everything || (ownCommits.isEmpty && !isUncommitted) ? .uncommitted : .everything)
    }

    var everythingTitle: String { pullRequest == nil ? "Entire branch" : "Entire PR" }

    /// Where a commit comes in the branch, counting from the first.
    func position(of commit: Commit) -> (index: Int, count: Int)? {
        let own = ownCommits
        return own.firstIndex { $0.id == commit.id }.map { (own.count - $0, own.count) }
    }

    var pickedCommit: Commit? {
        guard case .commit(let id) = scope else { return nil }
        return history.first { $0.id == id }
    }

    /// Cut from somewhere, with no commits of its own yet.
    var isEmptyBranch: Bool { baseRef != nil && ownCommits.isEmpty && !isDetached && !isOnDefaultBranch }

    /// The default branch has no commits of its own, so its latest stands
    /// in. On a new branch that would be someone else's work.
    private func keepScope() {
        guard !isUncommitted, pickedCommit == nil else { return }
        if ownCommits.isEmpty, !isEmptyBranch, let first = history.first {
            scope = .commit(first.id)
        } else {
            scope = .everything
        }
    }

    // MARK: - Doing things

    /// Runs after whatever's already going. `undo` in the result becomes
    /// what ⌘Z takes back.
    func enqueue(_ work: @escaping () async throws -> Void) {
        let before = queue
        pending += 1
        queue = Task { [weak self] in
            await before?.value
            guard let self else { return }
            do { try await work() } catch { self.show(error) }
            await self.reload()
            // Until then the lines on screen are the old ones, and pressing
            // Undo again would act on those.
            await self.paneToLoad()
            self.pending -= 1
        }
    }

    /// For checks: waits until everything asked for has happened.
    func settle() async {
        await queue?.value
        await reload()
        await paneToLoad()
        await colorTask?.value
        await findTask?.value
        await stackTask?.value
    }

    func show(_ text: String, undo: (() async throws -> Void)? = nil) {
        if undo != nil { lastUndo = undo }
        present(DiffToast(text: text, canUndo: undo != nil), seconds: AppConfig.Diff.toastSeconds)
    }

    public func show(_ error: Error) {
        if error is CancellationError { return }
        present(DiffToast(text: AppState.describe(error), isError: true), seconds: AppConfig.Diff.errorSeconds)
    }

    private func present(_ new: DiffToast, seconds: Double) {
        toast = new
        toastTimer?.cancel()
        toastTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, self?.toast?.id == new.id else { return }
            self?.toast = nil
        }
    }
}
