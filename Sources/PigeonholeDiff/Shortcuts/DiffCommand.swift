import Foundation

public enum DiffCommandGroup: String, CaseIterable, Sendable {
    case files = "Files", git = "Git", view = "View"
}

/// Everything a diff window does from the keyboard. ⌘ and ⌥ do things and
/// work while you're typing; bare keys only change what you're looking at.
public enum DiffCommand: String, CaseIterable, Sendable {
    case nextFile, previousFile, nextChange, previousChange
    case stageFile, stageChange, stageAll, discardFile, undoChange, openInEditor, undoLast
    case message, commit, amend, reset, sync, push, pull, stashes, pullRequest, review, reviewers
    case goTo, find, nextMatch, previousMatch, scopes, changes, history, olderCommit, newerCommit, wholeFile, sideBySide, wrap, largerCode, smallerCode, fullScreen, settings, shortcuts

    public var title: String { details.title }
    public var group: DiffCommandGroup { details.group }
    public var standard: KeyCombo { KeyCombo(details.key) }

    private var details: (title: String, key: String, group: DiffCommandGroup) {
        switch self {
        case .nextFile: ("Next file", "⌘↓", .files)
        case .previousFile: ("Previous file", "⌘↑", .files)
        case .nextChange: ("Next change in file", "↓", .files)
        case .previousChange: ("Previous change in file", "↑", .files)
        case .stageFile: ("Stage or unstage file", "⌘S", .files)
        case .stageChange: ("Stage or unstage this change", "⇧⌘S", .files)
        case .stageAll: ("Stage everything", "⇧⌘A", .files)
        case .discardFile: ("Discard file", "⌘⌫", .files)
        case .undoChange: ("Undo this change", "⇧⌘⌫", .files)
        case .openInEditor: ("Open in editor", "⌘O", .files)
        case .undoLast: ("Undo the last thing", "⌘Z", .files)
        case .message: ("Jump to the commit box and back", "⌘L", .git)
        case .commit: ("Commit", "⌘↩", .git)
        case .amend: ("Amend: add staged changes to the last commit", "⌥⌘A", .git)
        case .reset: ("Reset: undo the last commit, back to staged", "⌥⌘R", .git)
        case .sync: ("Sync menu", "⌘Y", .git)
        case .push: ("Push", "⌘U", .git)
        case .pull: ("Pull", "⌘D", .git)
        case .stashes: ("Stashes", "⌥⌘S", .git)
        case .pullRequest: ("Comments and merge", "⌘I", .git)
        case .review: ("Review this PR", "⌘R", .git)
        case .reviewers: ("Add reviewers", "⇧⌘R", .git)
        case .goTo: ("Go to…", "⌘K", .view)
        case .find: ("Find in the code", "⌘F", .view)
        case .nextMatch: ("Next match", "⌘G", .view)
        case .previousMatch: ("Previous match", "⇧⌘G", .view)
        case .scopes: ("Choose what to look at", "3", .view)
        case .changes: ("Current changes", "1", .view)
        case .history: ("Entire PR, or back to current", "2", .view)
        case .olderCommit: ("Older commit", "[", .view)
        case .newerCommit: ("Newer commit", "]", .view)
        case .wholeFile: ("Whole file or only changes", "E", .view)
        case .sideBySide: ("Side by side", "V", .view)
        case .wrap: ("Wrap long lines", "W", .view)
        case .largerCode: ("Larger code", "⌘+", .view)
        case .smallerCode: ("Smaller code", "⌘-", .view)
        case .fullScreen: ("Full screen", "F", .view)
        case .settings: ("Settings", ",", .view)
        case .shortcuts: ("All shortcuts", "?", .view)
        }
    }

    /// In a text box these keys edit the text instead.
    public var restsWhileTyping: Bool { [.discardFile, .undoChange, .undoLast].contains(self) }
}

/// The keys in force: the defaults, with whatever you changed on top.
public struct ShortcutMap: Equatable, Sendable {
    public private(set) var changed: [DiffCommand: KeyCombo] = [:]

    public init() {}

    public var isCustomized: Bool { !changed.isEmpty }

    public func key(for command: DiffCommand) -> KeyCombo { changed[command] ?? command.standard }

    public func command(for key: KeyCombo) -> DiffCommand? {
        DiffCommand.allCases.first { self.key(for: $0) == key }
    }

    /// What a press does. ⌘= is ⌘+ without the shift, so it counts as that
    /// until you give it a job of its own.
    public func command(pressing key: KeyCombo) -> DiffCommand? {
        command(for: key) ?? (key == KeyCombo("⌘=") ? command(for: KeyCombo("⌘+")) : nil)
    }

    /// Taking a key that's in use swaps the two, so nothing ends up without
    /// one. Returns the command it swapped with.
    @discardableResult
    public mutating func set(_ key: KeyCombo, for command: DiffCommand) -> DiffCommand? {
        let old = self.key(for: command)
        guard key != old else { return nil }
        let other = self.command(for: key)
        changed[command] = key
        if let other { changed[other] = old }
        changed = changed.filter { $0.value != $0.key.standard }
        return other
    }

    @discardableResult
    public mutating func reset(_ command: DiffCommand) -> DiffCommand? { set(command.standard, for: command) }

    public mutating func resetAll() { changed = [:] }

    // MARK: Saving

    public var saved: [String: String] {
        Dictionary(uniqueKeysWithValues: changed.map { ($0.key.rawValue, $0.value.text) })
    }

    public init(saved: [String: String]) {
        for (name, text) in saved {
            if let command = DiffCommand(rawValue: name), !text.isEmpty { changed[command] = KeyCombo(text) }
        }
        // A hand-edited or older file could give two commands one key.
        let keys = DiffCommand.allCases.map(key(for:))
        if Set(keys).count != keys.count { changed = [:] }
    }
}
