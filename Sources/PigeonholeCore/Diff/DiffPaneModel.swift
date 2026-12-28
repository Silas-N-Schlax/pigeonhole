import Foundation
import PigeonholeDiff

/// What the code side of the window is showing.
struct DiffPaneModel {
    var files: [FileDiff] = []
    var styles: [String: FileStyles] = [:]
    var layout = DiffLayout()
    var rows: [DiffRow] = []
    var current: ChangeRef?
    /// Names what's shown, so scrolling only resets when it changes.
    var key = ""
    /// Bumped to bring the current change, or a file, into view.
    var reveal: Reveal?
    /// Lines that weren't there a moment ago, by path.
    var fresh: [String: Set<Int>] = [:]
    var freshAt = Date.distantPast
    /// Tells the code view the files or their colors changed.
    var version = 0
    var isLoading = false
    /// Why there's nothing to show, when that's down to an error.
    var failure: String?

    struct Reveal: Equatable {
        enum Place: Equatable { case top, change(ChangeRef), file(Int), match(FindMatch) }

        let place: Place
        let id: Int
    }

    var changes: [ChangeRef] {
        files.enumerated().flatMap { index, file in file.changes.map { ChangeRef(file: index, change: $0.id) } }
    }

    var additions: Int { files.reduce(0) { $0 + $1.additions } }
    var deletions: Int { files.reduce(0) { $0 + $1.deletions } }

    mutating func show(_ place: Reveal.Place) { reveal = Reveal(place: place, id: (reveal?.id ?? 0) + 1) }
}

extension DiffSession {
    /// Reads what's picked and lays it out. A newer call cancels an older
    /// one, so flicking through files never shows the wrong one.
    func showPane() {
        paneTask?.cancel()
        paneTask = Task { [weak self] in await self?.loadPane() }
    }

    /// Lays out what's already loaded again, after a view setting changes.
    func relayout() {
        pane.layout.showsWholeFile = settings.showsWholeFile
        pane.layout.isSplit = settings.isSplit
        pane.rows = pane.layout.rows(for: pane.files)
        pane.version += 1
        if let current = pane.current { pane.show(.change(current)) }
    }

    func open(fold key: String) {
        pane.layout.opened.insert(key)
        pane.rows = pane.layout.rows(for: pane.files)
        pane.version += 1
    }

    private func loadPane() async {
        let (key, showsHeaders) = isUncommitted ? ("file:" + (selectedFile ?? ""), false) : ("scope:\(scope)", true)
        do {
            pane.isLoading = pane.key != key
            let files = isUncommitted ? try await changedFile() : try await pickedFiles()
            guard !Task.isCancelled else { return }
            pane.isLoading = false
            pane.failure = nil
            let isNew = pane.key != key
            guard isNew || files != pane.files || pane.layout.showsHeaders != showsHeaders else {
                jumpToWanted()
                return await fillIn()
            }
            if isNew {
                pane.layout.opened = []
                pane.fresh = [:]
                pane.styles = [:]
                find?.forget()
            } else if isUncommitted {
                markFresh(files)
            }
            pane.key = key
            pane.files = files
            pane.layout.showsHeaders = showsHeaders
            pane.layout.showsWholeFile = settings.showsWholeFile
            pane.layout.isSplit = settings.isSplit
            pane.rows = pane.layout.rows(for: files)
            pane.version += 1
            let changes = pane.changes
            if let current = pane.current, !changes.contains(current) {
                pane.current = changes.last { $0.file == current.file && $0.change < current.change } ?? changes.first
            }
            if pane.current == nil { pane.current = changes.first }
            if isNew {
                // Something asked for in the last file mustn't move this one.
                if isUncommitted, let current = pane.current { pane.show(.change(current)) } else { pane.show(.top) }
            }
            jumpToWanted()
            lookAgain()
            recolor()
            await fillIn(isOpening: isNew)
        } catch {
            guard !Task.isCancelled else { return }
            pane.isLoading = false
            wantedPath = nil
            // The file went away between listing it and reading it. The
            // reload already on its way will pick another.
            if isUncommitted, let file, !FileManager.default.fileExists(atPath: path(of: file)?.path ?? "") { return }
            // What was here before belongs to something else.
            if pane.key != key {
                (pane.key, pane.files, pane.rows, pane.current) = (key, [], [], nil)
                find?.forget()
            }
            if pane.files.isEmpty { pane.failure = AppState.describe(error) } else { show(error) }
        }
    }

    /// GitHub only sends the lines around each change, so for whole files
    /// the rest comes separately, once the changes are already up.
    private func fillIn(isOpening: Bool = false) async {
        guard repository == nil, settings.showsWholeFile, let (name, commit) = remoteDiff, !filledDiffs.contains(name) else { return }
        let paths = pane.files.filter { !$0.isBinary && ![.added, .deleted].contains($0.status) && !$0.changes.isEmpty }.map(\.path)
        guard !paths.isEmpty else { return }
        let request = "\(name) \(commit)"
        let task = filling[request] ?? Task { [services, target] in
            try await services.client().fetchContents(owner: target.owner, repo: target.repo, commit: commit, paths: paths)
        }
        filling[request] = task
        do {
            let contents = try await task.value
            guard !Task.isCancelled else { return }
            let files = pane.files.map { file in contents[file.path].flatMap { file.filled(from: Data($0.utf8)) } ?? file }
            cachedDiffs[name] = files
            filledDiffs.insert(name)
            filling[request] = nil
            guard files != pane.files else { return }
            pane.files = files
            let isAtTop = isOpening && pane.current == pane.changes.first
            pane.rows = pane.layout.rows(for: files)
            pane.version += 1
            if !isAtTop, let current = pane.current { pane.show(.change(current)) }
            lookAgain()
            recolor()
        } catch {
            filling[request] = nil
            guard !Task.isCancelled else { return }
            show(error)
        }
    }

    /// What `cachedDiffs` calls the diff on screen, and its newest commit.
    private var remoteDiff: (name: String, commit: String)? {
        switch scope {
        case .uncommitted: nil
        case .everything: details.map { ("pr", $0.headCommit) }
        case .commit(let id): (id, id)
        }
    }

    private func jumpToWanted() {
        guard let path = wantedPath else { return }
        wantedPath = nil
        if let index = pane.files.firstIndex(where: { $0.path == path }) { jump(toFile: index) }
    }

    private func color(_ files: [FileDiff]) async {
        let isDark = services.isDark()
        for file in files {
            guard let styles = await services.highlighter.styles(for: file, isDark: isDark) else { continue }
            guard !Task.isCancelled else { return }
            pane.styles[file.path] = styles
            pane.version += 1
        }
    }

    func recolor() {
        let files = pane.files
        colorTask?.cancel()
        colorTask = Task { [weak self] in await self?.color(files) }
    }

    private func markFresh(_ files: [FileDiff]) {
        guard let new = files.first, let old = pane.files.first, new.path == old.path else { return }
        var seen = Set(old.changes.flatMap(\.added).map(\.text))
        for case .context(let lines) in old.segments { seen.formUnion(lines.map(\.text)) }
        let lines = new.changes.flatMap(\.added).filter { !seen.contains($0.text) }.compactMap(\.new)
        guard !lines.isEmpty else { return }
        pane.fresh = [new.path: Set(lines)]
        pane.freshAt = .now
    }

    private func changedFile() async throws -> [FileDiff] {
        guard let repository, let file else { return [] }
        return [try await repository.diff(file)]
    }

    private func pickedFiles() async throws -> [FileDiff] {
        switch scope {
        case .uncommitted: return []
        case .everything:
            guard let repository else { return try await remember("pr") { try await self.fetchPullRequestDiff() } }
            guard let mergeBase, let tip = history.first?.id else { return [] }
            return try await remember("\(mergeBase)..\(tip)") { try await repository.diff(from: mergeBase, to: tip) }
        case .commit(let id):
            guard let commit = pickedCommit else { return [] }
            return try await remember(id) {
                if let repository = self.repository { return try await repository.diff(of: commit) }
                return try await self.services.client().fetchDiff(owner: self.target.owner, repo: self.target.repo, commit: id)
            }
        }
    }

    private func fetchPullRequestDiff() async throws -> [FileDiff] {
        guard let pr = pullRequest else { return [] }
        return try await services.client().fetchDiff(owner: pr.owner, repo: pr.repo, number: pr.number)
    }

    /// Commits never change, so neither do their diffs.
    private func remember(_ key: String, _ load: () async throws -> [FileDiff]) async throws -> [FileDiff] {
        if let known = cachedDiffs[key] { return known }
        let files = try await load()
        cachedDiffs[key] = files
        return files
    }

    func path(of file: ChangedFile) -> URL? { repository?.directory.appendingPathComponent(file.path) }
}
