import AppKit
import Carbon.HIToolbox
import PigeonholeDiff

/// The ⌘K menu, and the one that picks what to look at: what's typed, and which row is lit.
struct GoToMenu {
    struct Row: Identifiable {
        enum Action { case scope(DiffScope), place(DiffTarget), file(ChangedFile), pathInHistory(Int), command(DiffCommand) }

        let id: String
        let title: String
        var detail = ""
        var section: String?
        var isDirty = false
        var keys: String?
        let action: Action

        var scope: DiffScope? { if case .scope(let scope) = action { scope } else { nil } }
    }

    var query = ""
    var index = 0
}

extension DiffSession {
    // MARK: - The menu

    /// Empty, it's a way to switch. Typing also finds files and commands.
    var menuRows: [GoToMenu.Row] {
        let words = menu.query.lowercased().split(separator: " ")
        func matches(_ text: String) -> Bool { words.allSatisfy { text.lowercased().contains($0) } }
        func command(_ command: DiffCommand, section: String) -> GoToMenu.Row {
            GoToMenu.Row(id: command.rawValue, title: command.title, section: section, keys: settings.key(for: command), action: .command(command))
        }
        if overlay == .shortcuts {
            return DiffCommandGroup.allCases.flatMap { group in
                DiffCommand.allCases.filter { $0.group == group && matches($0.title) }.map { command($0, section: group.rawValue) }
            }
        }
        if overlay == .scope { return scopeRows(matches) }
        let layers = (stack?.layers ?? []).reversed().filter { $0.number != layer?.number && matches("\($0.title) \($0.branch) #\($0.number)") }
            .compactMap { layer in
                target(for: layer).map {
                    GoToMenu.Row(id: "layer \(layer.number)", title: layer.title, detail: "#\(layer.number), \(layer.standing.label.lowercased())", section: isStacked ? "This stack" : "Builds on each other", action: .place($0))
                }
            }
        let here = Set((stack?.layers ?? []).compactMap { target(for: $0)?.id } + [target.id])
        let found = services.places().filter { !here.contains($0.id) && (words.isEmpty || matches("\($0.title) \($0.target.branch) \($0.target.repoLabel)")) }
        let ticket = ticketKey
        let sameCard = found.filter { ticket != nil && $0.ticketKey == ticket }
            .map { GoToMenu.Row(id: "place " + $0.id, title: $0.title, detail: $0.whereabouts, section: ticket, isDirty: $0.changedFiles > 0, action: .place($0.target)) }
        let hasGroups = !words.isEmpty || !layers.isEmpty || !sameCard.isEmpty
        let places = sameCard + found.filter { ticket == nil || $0.ticketKey != ticket }
            .map { GoToMenu.Row(id: "place " + $0.id, title: $0.title, detail: $0.target.repo, section: hasGroups ? "Go to" : nil, isDirty: $0.changedFiles > 0, action: .place($0.target)) }
        guard !words.isEmpty else { return layers + places }
        let files: [GoToMenu.Row] = isUncommitted
            ? files.filter { matches($0.path) }.map {
                GoToMenu.Row(id: "file " + $0.id, title: $0.name, detail: $0.side == .staged ? "staged" : $0.folder, section: "Files", action: .file($0))
            }
            : pane.files.enumerated().filter { matches($1.path) }.map {
                GoToMenu.Row(id: "path " + $1.path, title: FilePath.name($1.path), detail: FilePath.folder($1.path), section: "Files", action: .pathInHistory($0))
            }
        let commands = DiffCommand.allCases.filter { $0 != .goTo && matches($0.title) }.map { command($0, section: "Do") }
        return files + layers + places + commitRows(history, matches, section: "Commits").prefix(Self.commitsInGoTo) + commands
    }

    private static let commitsInGoTo = 8

    private var ticketKey: String? { TicketKey.of(title: details?.title ?? pullRequest?.title, branch: branch) }

    /// Nil when all that's known is the commit the branch was cut from.
    private var baseName: String? { baseRef.flatMap { $0.hasPrefix("refs/") ? FilePath.name($0) : nil } }

    private func scopeRows(_ matches: (String) -> Bool) -> [GoToMenu.Row] {
        var rows: [GoToMenu.Row] = []
        if target.isEditable {
            let count = status?.fileCount ?? 0
            rows.append(GoToMenu.Row(id: "uncommitted", title: "Uncommitted", detail: count == 0 ? "Nothing" : plural(count, "file"), action: .scope(.uncommitted)))
        }
        let own = ownCommits
        if !own.isEmpty {
            rows.append(GoToMenu.Row(id: "everything", title: everythingTitle, detail: plural(max(own.count, details?.commitCount ?? 0), "commit"), action: .scope(.everything)))
        }
        let base = own.isEmpty ? "Commits" : "Before this, on \(baseName ?? "the base branch")"
        return rows.filter { matches($0.title) } + commitRows(own, matches, section: "Commits")
            + commitRows(history.filter { !$0.isOwn }, matches, section: base)
    }

    private func commitRows(_ commits: [Commit], _ matches: (String) -> Bool, section: String) -> [GoToMenu.Row] {
        commits.filter { matches("\($0.subject) \($0.author) \($0.shortID)") }.map {
            GoToMenu.Row(id: "commit " + $0.id, title: $0.subject, detail: "\($0.author) · \(Age.short(from: $0.date, to: .now))", section: section, action: .scope(.commit($0.id)))
        }
    }

    /// A place takes over this window, unless you ask for another.
    func run(_ row: GoToMenu.Row, inNewWindow: Bool = false) {
        overlay = nil
        switch row.action {
        case .scope(let scope): look(at: scope)
        case .place(let target): if !inNewWindow, let onGoTo { onGoTo(target, nil) } else { services.openWindow(target) }
        case .file(let file): select(file)
        case .pathInHistory(let index): jump(toFile: index)
        case .command(let command): perform(command)
        }
    }

    private func moveMenu(by step: Int) {
        let count = menuRows.count
        if count > 0 { menu.index = (menu.index + step + count) % count }
    }

    // MARK: - Keys

    /// Whether the press was ours. Anything else goes on to the text box or
    /// the menu bar as usual.
    public func handle(_ event: NSEvent) -> Bool {
        let editor = event.window?.firstResponder as? NSTextView
        // Mid-word in Japanese, say, these keys pick the characters.
        if editor?.hasMarkedText() == true { return false }
        return handle(
            KeyCombo(event: event), isEscape: Int(event.keyCode) == kVK_Escape, isTyping: editor?.isEditable == true
        )
    }

    func handle(_ key: KeyCombo?, isEscape: Bool = false, isTyping: Bool = false) -> Bool {
        if isEscape { return escape() }
        guard let key else { return false }
        let command = settings.shortcuts.command(pressing: key)
        // Nothing open gets in the way of these: stashes show code too.
        if let command, [.largerCode, .smallerCode].contains(command), key.isStrong || !isTyping {
            perform(command)
            return true
        }
        if [.scope, .goTo, .shortcuts].contains(overlay) {
            switch key.text {
            case "↓": moveMenu(by: 1)
            case "↑": moveMenu(by: -1)
            case "↩", "⌃↩":
                if menuRows.indices.contains(menu.index) { run(menuRows[menu.index], inNewWindow: key.text == "⌃↩") }
            default:
                // Until you type, the keys that pick work in here too.
                if overlay == .scope, menu.query.isEmpty, let command, [.scopes, .changes, .history].contains(command) {
                    overlay = nil
                    if command != .scopes { look(at: command == .changes ? .uncommitted : .everything) }
                    return true
                }
                guard let command, key.isStrong || (overlay == .shortcuts && command == .shortcuts && menu.query.isEmpty), command.opensOverlay else { return false }
                perform(command)
            }
            return true
        }
        if overlay == .reviewers {
            let rows = reviewerRows
            switch key.text {
            case "↓", "↑": if !rows.isEmpty { menu.index = (menu.index + (key.text == "↓" ? 1 : -1) + rows.count) % rows.count }
            case "↩": if rows.indices.contains(menu.index) { toggle(rows[menu.index]) }
            case "⌘↩": askReviewers()
            default:
                guard let command, key.isStrong, command.opensOverlay else { return false }
                perform(command)
            }
            return true
        }
        // Italic in a reply, and the way out everywhere else.
        if isTyping, overlay == .pullRequest || overlay == .review, ["⌘I", "⌘B", "⌘E", "⌘↩"].contains(key.text) { return false }
        if overlay == .pullRequest, !isTyping, let command, [.olderCommit, .newerCommit].contains(command) {
            stepStack(up: command == .newerCommit)
            return true
        }
        if overlay != nil {
            if overlay == .stashes, !isTyping, ["↓", "↑"].contains(key.text) {
                moveStash(by: key.text == "↓" ? 1 : -1)
                return true
            }
            guard let command, command.opensOverlay || (command == .undoLast && !isTyping), !isTyping || key.isStrong else { return false }
            perform(command)
            return true
        }
        if isTyping, isTypingFind, ["↩", "⇧↩"].contains(key.text) {
            stepMatch(by: key.text == "↩" ? 1 : -1)
            return true
        }
        if key.text == "Space", !isTyping {
            perform(.stageFile)
            return true
        }
        guard let command, !isTyping || (key.isStrong && !command.restsWhileTyping) else { return false }
        perform(command)
        return true
    }

    /// Backs out of one thing at a time, innermost first.
    private func escape() -> Bool {
        if isMergeMenuOpen {
            isMergeMenuOpen = false
        } else if isConfirmingMerge {
            isConfirmingMerge = false
        } else if replyingTo != nil {
            replyingTo = nil
        } else if overlay != nil {
            overlay = nil
        } else if isSyncOpen {
            isSyncOpen = false
        } else if isWritingMessage {
            messageFocus += 1
        } else if find != nil {
            closeFind()
        } else if toast != nil {
            toast = nil
        } else {
            return false
        }
        return true
    }
}

private extension DiffCommand {
    var opensOverlay: Bool { [.scopes, .goTo, .shortcuts, .stashes, .pullRequest, .review, .reviewers].contains(self) }
}
