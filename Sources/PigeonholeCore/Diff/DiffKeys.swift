import AppKit
import Carbon.HIToolbox
import PigeonholeDiff

/// The ⌘K menu: what's typed, and which row is lit.
struct GoToMenu {
    struct Row: Identifiable {
        enum Action { case place(DiffTarget), file(ChangedFile), pathInHistory(Int), command(DiffCommand) }

        let id: String
        let title: String
        var detail = ""
        var section: String?
        var isDirty = false
        var keys: String?
        let action: Action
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
        let places = services.places().filter { $0.id != target.id && (words.isEmpty || matches("\($0.title) \($0.target.branch) \($0.target.repoLabel)")) }
            .map { GoToMenu.Row(id: "place " + $0.id, title: $0.title, detail: $0.target.repo, section: words.isEmpty ? nil : "Go to", isDirty: $0.changedFiles > 0, action: .place($0.target)) }
        guard !words.isEmpty else { return places }
        let files: [GoToMenu.Row] = tab == .changes
            ? files.filter { matches($0.path) }.map {
                GoToMenu.Row(id: "file " + $0.id, title: $0.name, detail: $0.side == .staged ? "staged" : $0.folder, section: "Files", action: .file($0))
            }
            : pane.files.enumerated().filter { matches($1.path) }.map {
                GoToMenu.Row(id: "path " + $1.path, title: FilePath.name($1.path), detail: FilePath.folder($1.path), section: "Files", action: .pathInHistory($0))
            }
        let commands = DiffCommand.allCases.filter { $0 != .goTo && matches($0.title) }.map { command($0, section: "Do") }
        return files + places + commands
    }

    /// A place takes over this window, unless you ask for another.
    func run(_ row: GoToMenu.Row, inNewWindow: Bool = false) {
        overlay = nil
        switch row.action {
        case .place(let target): if !inNewWindow, let onGoTo { onGoTo(target) } else { services.openWindow(target) }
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
        let command = settings.shortcuts.command(for: key)
        if overlay == .goTo || overlay == .shortcuts {
            switch key.text {
            case "↓": moveMenu(by: 1)
            case "↑": moveMenu(by: -1)
            case "↩", "⌃↩":
                if menuRows.indices.contains(menu.index) { run(menuRows[menu.index], inNewWindow: key.text == "⌃↩") }
            default:
                guard let command, key.isStrong || (overlay == .shortcuts && command == .shortcuts && menu.query.isEmpty), command.opensOverlay else { return false }
                perform(command)
            }
            return true
        }
        // Italic in a reply, and the way out everywhere else.
        if isTyping, overlay == .pullRequest, ["⌘I", "⌘B", "⌘E", "⌘↩"].contains(key.text) { return false }
        if overlay != nil {
            if overlay == .stashes, !isTyping, ["↓", "↑"].contains(key.text) {
                moveStash(by: key.text == "↓" ? 1 : -1)
                return true
            }
            guard let command, command.opensOverlay || (command == .undoLast && !isTyping), !isTyping || key.isStrong else { return false }
            perform(command)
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
        } else if toast != nil {
            toast = nil
        } else {
            return false
        }
        return true
    }
}

private extension DiffCommand {
    var opensOverlay: Bool { [.goTo, .shortcuts, .stashes, .pullRequest].contains(self) }
}
