import AppKit
import PigeonholeDiff

extension DiffSession {
    // MARK: - Commands

    public func perform(_ command: DiffCommand) {
        switch command {
        case .nextFile: moveFile(by: 1)
        case .previousFile: moveFile(by: -1)
        case .nextChange: moveChange(by: 1)
        case .previousChange: moveChange(by: -1)
        case .stageFile: if isUncommitted, let file { toggle(file) }
        case .stageChange: if let current = pane.current { toggle(current) }
        case .stageAll: stageAll()
        case .discardFile: if isUncommitted, let file, file.side == .work { discard([file]) }
        case .undoChange: if let current = pane.current { discard(current) }
        case .openInEditor: openInEditor()
        case .undoLast: undoLast()
        case .message: focusMessage()
        case .commit: commit()
        case .amend: amend()
        case .reset: uncommit()
        case .sync: if target.isEditable { isSyncOpen.toggle() }
        case .push: push()
        case .pull: pull()
        case .stashes: if target.isEditable { toggle(.stashes) }
        case .pullRequest: if pullRequest != nil { toggle(.pullRequest) }
        case .review: if canReview { toggle(.review) }
        case .reviewers: if canAskReviewers { toggle(.reviewers) }
        case .goTo: toggle(.goTo)
        case .find: openFind()
        case .nextMatch: stepMatch(by: 1)
        case .previousMatch: stepMatch(by: -1)
        case .scopes: toggle(.scope)
        case .changes: look(at: .uncommitted)
        case .history: toggleEverything()
        case .olderCommit: step(newer: false)
        case .newerCommit: step(newer: true)
        case .wholeFile:
            settings.showsWholeFile.toggle()
            pane.layout.opened = []
            relayout()
            if repository == nil { showPane() }
        case .sideBySide:
            settings.isSplit.toggle()
            relayout()
        case .wrap: settings.wraps.toggle()
        case .largerCode: settings.changeCodeSize(by: 1)
        case .smallerCode: settings.changeCodeSize(by: -1)
        case .fullScreen: onToggleFullScreen?()
        case .settings: services.openSettings()
        case .shortcuts: toggle(.shortcuts)
        }
    }

    /// The key that opened something closes it too.
    func toggle(_ overlay: DiffOverlay) {
        isSyncOpen = false
        focusedThread = nil
        self.overlay = self.overlay == overlay ? nil : overlay
        menu = GoToMenu()
        (isMergeMenuOpen, isConfirmingMerge) = (false, false)
        if self.overlay == .pullRequest { Task { await loadDetails() } }
        if self.overlay == .review { reviewHead = details?.headCommit ?? "" }
        if self.overlay == .reviewers {
            leadingReviewers = Set(pickedReviewers.map(\.id))
            Task { await loadReviewers() }
        }
        if self.overlay == .stashes { select(stashes.first) }
        if self.overlay == .scope { menu.index = menuRows.firstIndex { $0.scope == scope } ?? 0 }
    }

    // MARK: - Moving

    private func moveFile(by step: Int) {
        if !isUncommitted {
            guard !pane.files.isEmpty else { return }
            let index = max(0, min(pane.files.count - 1, (pane.current?.file ?? 0) + step))
            jump(toFile: index)
            return
        }
        let files = files
        guard !files.isEmpty else { return }
        let index = files.firstIndex { $0.id == selectedFile } ?? (step > 0 ? -1 : files.count)
        select(files[max(0, min(files.count - 1, index + step))])
    }

    func jump(toFile index: Int) {
        pane.current = pane.changes.first { $0.file == index } ?? ChangeRef(file: index, change: 0)
        pane.show(.file(index))
    }

    /// You scrolled into another file, so the list and the arrows follow.
    func reached(file index: Int) {
        guard !isUncommitted, pane.current?.file != index, pane.files.indices.contains(index) else { return }
        pane.current = pane.changes.first { $0.file == index } ?? ChangeRef(file: index, change: 0)
    }

    /// Goes round inside the file, and never on to the next one.
    private func moveChange(by step: Int) {
        let file = pane.current?.file ?? 0
        let changes = pane.changes.filter { $0.file == file }
        guard !changes.isEmpty else { return }
        let index = changes.firstIndex { $0 == pane.current } ?? (step > 0 ? -1 : 0)
        let next = changes[(index + step + changes.count) % changes.count]
        pane.current = next
        pane.show(.change(next))
    }

    // MARK: - Staging

    /// Marks, resolves and other in-between states stage like any change.
    func toggle(_ file: ChangedFile) {
        guard let repository, target.isEditable else { return }
        enqueue { file.side == .staged ? try await repository.unstage(file) : try await repository.stage(file) }
    }

    func stageAll() {
        guard let repository, target.isEditable, !work.isEmpty else { return }
        enqueue { try await repository.stageAll() }
    }

    func unstageAll() {
        guard let repository, target.isEditable, !staged.isEmpty else { return }
        enqueue { try await repository.unstageAll() }
    }

    /// The change and the file it's in, as shown. Git refuses the patch if
    /// the file has moved on since.
    private func resolve(_ ref: ChangeRef) -> (file: ChangedFile, diff: FileDiff, change: Change)? {
        guard isUncommitted, target.isEditable, let file, let diff = pane.files.first, diff.path == file.path,
              let change = diff.changes.first(where: { $0.id == ref.change }) else { return nil }
        return (file, diff, change)
    }

    func toggle(_ ref: ChangeRef) {
        // A second press before the first lands would hit the wrong lines.
        guard !isBusy, let repository, let (file, diff, change) = resolve(ref) else { return }
        if file.isAllOrNothing { return toggle(file) }
        enqueue {
            file.side == .staged ? try await repository.unstage(change, of: diff) : try await repository.stage(change, of: diff)
        }
    }

    // MARK: - Discarding

    func discard(_ files: [ChangedFile]) {
        guard !isBusy, let repository, target.isEditable, !files.isEmpty else { return }
        enqueue { [weak self] in
            let undo = try await repository.discard(files)
            let gone = files.filter { !$0.isSubmodule }
            let what = gone.count == 1 ? gone[0].name : plural(gone.count, "file")
            self?.show("Discarded \(what)", undo: undo.callAsFunction)
        }
    }

    func discard(_ ref: ChangeRef) {
        guard !isBusy, let repository, let (file, diff, change) = resolve(ref), file.side == .work else { return }
        if file.isAllOrNothing { return discard([file]) }
        enqueue { [weak self] in
            let undo = try await repository.discard(change, of: diff)
            self?.show("Undid a change in \(file.name)", undo: undo.callAsFunction)
        }
    }

    func undoLast() {
        guard let undo = lastUndo else { return }
        lastUndo = nil
        enqueue { [weak self] in
            try await undo()
            self?.show("Put back")
        }
    }

    // MARK: - Committing

    var canCommit: Bool { target.isEditable && status?.isClean == false }

    func focusMessage() {
        guard target.isEditable else { return }
        guard isUncommitted else {
            awaitsMessage = canCommit
            return look(at: .uncommitted)
        }
        messageFocus += 1
    }

    func commit() {
        guard let repository, target.isEditable, isUncommitted, !isBusy else { return }
        guard canCommit else { return show(GitFailure("Nothing to commit")) }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            messageShake += 1
            if !isWritingMessage { messageFocus += 1 }
            return
        }
        let branch = isDetached ? "detached HEAD" : branch
        enqueue { [weak self] in
            let undo = try await repository.commit(text)
            self?.message = ""
            self?.lastUndo = nil
            self?.show("Committed to \(branch)", undo: undo.map { undo in {
                try await undo()
                if self?.message.isEmpty == true { self?.message = text }
            } })
            self?.services.didChange()
        }
    }

    func amend() {
        guard let repository, target.isEditable, !isBusy else { return }
        let text = message
        enqueue { [weak self] in
            let undo = try await repository.amend(message: text)
            self?.message = ""
            self?.show("Added to the last commit") {
                try await undo()
                if self?.message.isEmpty == true { self?.message = text }
            }
        }
    }

    func uncommit() {
        guard let repository, target.isEditable, !isBusy else { return }
        enqueue { [weak self] in
            let (text, undo) = try await repository.undoLastCommit()
            let filled = self?.message.isEmpty == true
            if filled { self?.message = text }
            self?.show("Undid the last commit. Its changes are staged") {
                try await undo()
                if filled, self?.message == text { self?.message = "" }
            }
        }
    }

    // MARK: - Syncing

    /// The branch to sync. A detached HEAD has none, and falling back to
    /// the one the window opened on would push commits you can't see.
    private func branchToSync() -> String? {
        guard target.isEditable, !isBusy else { return nil }
        if isDetached { show(GitFailure("No branch is checked out, so there’s nothing to sync")) }
        return isDetached ? nil : branch
    }

    func push() {
        guard let repository, let branch = branchToSync() else { return }
        guard !sync.outgoing.isEmpty || !sync.isPublished else { return show("Nothing to push") }
        let count = sync.outgoing.count
        enqueue { [weak self] in
            try await repository.push(branch: branch)
            self?.isSyncOpen = false
            self?.lastUndo = nil
            self?.show(count == 0 ? "\(branch) is on GitHub" : "Pushed \(plural(count, "commit"))")
            self?.services.didChange()
            await self?.loadDetails()
        }
    }

    func pull() {
        guard let repository, let branch = branchToSync() else { return }
        enqueue { [weak self] in
            try await repository.pull(branch: branch)
            self?.isSyncOpen = false
            self?.lastUndo = nil
            self?.show("Up to date with GitHub")
        }
    }

    func pullThenPush() {
        guard let repository, let branch = branchToSync() else { return }
        enqueue { [weak self] in
            try await repository.pull(branch: branch)
            self?.lastUndo = nil
            try await repository.push(branch: branch)
            self?.isSyncOpen = false
            self?.show("Pulled, then pushed")
            self?.services.didChange()
            await self?.loadDetails()
        }
    }

    // MARK: - Stashes

    var stash: Stash? { stashes.first { $0.id == selectedStash } }

    func select(_ stash: Stash?) {
        selectedStash = stash?.id
        stashTask?.cancel()
        guard let stash, let repository else {
            stashPane = DiffPaneModel()
            return
        }
        stashTask = Task { [weak self] in
            do {
                let files = try await repository.diff(of: stash)
                guard let self, !Task.isCancelled else { return }
                var pane = DiffPaneModel()
                pane.key = stash.id
                pane.files = files
                pane.layout.showsHeaders = true
                pane.rows = pane.layout.rows(for: files)
                pane.version = self.stashPane.version + 1
                self.stashPane = pane
                for file in files {
                    let styles = await self.services.highlighter.styles(for: file, isDark: self.services.isDark())
                    guard !Task.isCancelled else { return }
                    self.stashPane.styles[file.path] = styles
                    self.stashPane.version += 1
                }
            } catch { self?.show(error) }
        }
    }

    func moveStash(by step: Int) {
        guard !stashes.isEmpty else { return }
        let index = stashes.firstIndex { $0.id == selectedStash } ?? 0
        select(stashes[max(0, min(stashes.count - 1, index + step))])
    }

    func stash(named name: String) {
        guard let repository, target.isEditable else { return }
        enqueue { [weak self] in
            let undo = try await repository.stash(named: name)
            self?.show("Stashed", undo: undo.callAsFunction)
        }
    }

    func unstash(_ stash: Stash, keep: Bool) {
        guard let repository else { return }
        enqueue { [weak self] in
            try await repository.unstash(stash, keep: keep)
            self?.overlay = nil
            self?.look(at: .uncommitted)
            self?.show(keep ? "Applied “\(stash.name)”" : "Popped “\(stash.name)”")
        }
    }

    func drop(_ stash: Stash) {
        guard let repository else { return }
        enqueue { [weak self] in
            let undo = try await repository.drop(stash)
            self?.show("Deleted “\(stash.name)”", undo: undo.callAsFunction)
        }
    }

    // MARK: - The pull request

    /// Answers once GitHub has, so the box only empties when it worked.
    func send(_ work: @escaping (GitHubClient) async throws -> Void) async -> Bool {
        pending += 1
        defer { pending -= 1 }
        do {
            try await work(services.client())
            await loadDetails()
            services.didChange()
            return true
        } catch {
            show(error)
            return false
        }
    }

    func resolve(_ thread: CommentThread) async {
        _ = await send { try await $0.resolve(thread: thread.id) }
    }

    /// Remembers the commit on screen: a push that lands while you're
    /// deciding isn't part of what you said yes to.
    func startMerge() {
        guard let details, details.readiness.isReady else { return }
        isMergeMenuOpen = false
        mergeTitle = "\(details.title) (#\(details.number))"
        mergeHead = details.headCommit
        isConfirmingMerge = true
    }

    func merge(title: String) async -> Bool {
        guard let details else { return false }
        guard details.readiness.isReady, details.headCommit == mergeHead else {
            isConfirmingMerge = false
            show(GitFailure("The PR changed while you were deciding. Have another look."))
            return false
        }
        let method = mergeMethod
        let heading = method == .rebase || title.trimmingCharacters(in: .whitespaces).isEmpty ? nil : title
        let merged = await send { try await $0.merge(details, method: method, title: heading) }
        if merged { self.details?.state = .merged }
        return merged
    }

    /// Your usual way, unless this repo doesn't allow it.
    var mergeMethod: MergeMethod {
        let allowed = details?.methods ?? MergeMethod.allCases
        return allowed.contains(settings.mergeMethod) ? settings.mergeMethod : allowed.first ?? .squash
    }

    func openThread(_ id: String) {
        overlay = .pullRequest
        focusedThread = id
    }

    func showInDiff(_ thread: CommentThread) {
        overlay = nil
        scope = .everything
        wantedPath = thread.path
        showPane()
    }

    /// The line of the diff a comment is about. GitHub counts lines as of
    /// its own copy, so with commits you haven't pushed the number can be
    /// off, and the line's text is what finds it.
    func line(of thread: CommentThread) -> Int? {
        guard let path = thread.path, let line = thread.line, let file = pane.files.first(where: { $0.path == path }) else { return nil }
        guard let snippet = thread.snippet, !snippet.isEmpty else { 
            let isTip = scope == .everything || pickedCommit?.id == history.first?.id
            return isTip && details?.headCommit == history.first?.id ? line : nil
        }
        let old = thread.isOnOldSide
        let found = file.segments.flatMap { segment -> [DiffLine] in
            switch segment {
            case .context(let lines): lines
            case .change(let change): old ? change.removed : change.added
            case .gap: []
            }
        }.compactMap { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == snippet ? (old ? $0.old : $0.new) : nil }
        return found.min { abs($0 - line) < abs($1 - line) }
    }

    // MARK: - Elsewhere

    func openInEditor(_ file: ChangedFile? = nil) {
        guard let repository else { return }
        let path = file?.path ?? (isUncommitted ? self.file?.path : pane.current.map { pane.files[$0.file].path })
        guard let path else { return }
        let url = repository.directory.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return show(GitFailure("\(FilePath.name(path)) isn’t in this folder")) }
        let line = file == nil ? pane.current.flatMap { ref in
            pane.files.indices.contains(ref.file) ? pane.files[ref.file].changes.first { $0.id == ref.change }?.added.first?.new : nil
        } : nil
        services.openURL(Editor.link(to: url, line: line))
    }

    func openOnGitHub() {
        if let url = details?.url ?? pullRequest?.url { services.openURL(url) }
    }
}

enum Editor {
    /// Opens at the line in VS Code when it's here, and in whatever app you
    /// use for the file when it isn't.
    @MainActor
    static func link(to file: URL, line: Int?) -> URL {
        let probe = URL(string: "vscode://file")!
        guard NSWorkspace.shared.urlForApplication(toOpen: probe) != nil else { return file }
        var parts = URLComponents()
        parts.scheme = "vscode"
        parts.host = "file"
        parts.path = file.path + (line.map { ":\($0)" } ?? "")
        return parts.url ?? file
    }
}
