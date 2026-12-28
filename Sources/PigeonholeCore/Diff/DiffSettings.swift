import AppKit
import Observation
import PigeonholeDiff

public enum CardClick: String, CaseIterable, Sendable {
    case diff, gitHub
}

/// How diff windows look and what their keys do. Shared by every window
/// and kept between launches.
@MainActor
@Observable
public final class DiffSettings {
    public var click: CardClick { didSet { defaults.set(click.rawValue, forKey: Keys.click) } }
    public var mergeMethod: MergeMethod { didSet { defaults.set(mergeMethod.rawValue, forKey: Keys.mergeMethod) } }
    public var showsWholeFile: Bool { didSet { defaults.set(showsWholeFile, forKey: Keys.showsWholeFile) } }
    public var isSplit: Bool { didSet { defaults.set(isSplit, forKey: Keys.isSplit) } }
    public var wraps: Bool { didSet { defaults.set(wraps, forKey: Keys.wraps) } }
    /// Points, for the code alone. The app's text size goes on top.
    public private(set) var codeSize: CGFloat { didSet { defaults.set(Double(codeSize), forKey: Keys.codeSize) } }
    public private(set) var shortcuts: ShortcutMap { didSet { defaults.set(shortcuts.saved, forKey: Keys.shortcuts) } }
    /// Who you ask for reviews in each repo. Nobody until you pick.
    public private(set) var reviewers: [String: [ReviewerChoice]] {
        didSet { defaults.set(try? JSONEncoder().encode(reviewers), forKey: Keys.reviewers) }
    }
    /// Shows or hides every diff window, from any app.
    public var hotKey: HotKey {
        didSet {
            defaults.set(try? JSONEncoder().encode(hotKey), forKey: Keys.hotKey)
            onHotKeyChange?(hotKey)
        }
    }
    @ObservationIgnored public var onHotKeyChange: ((HotKey) -> Void)?
    private let defaults: UserDefaults

    private enum Keys {
        static let click = "diffClick", mergeMethod = "diffMergeMethod", showsWholeFile = "diffShowsWholeFile"
        static let isSplit = "diffIsSplit", wraps = "diffWraps", shortcuts = "diffShortcuts", hotKey = "diffHotKey"
        static let reviewers = "diffReviewers", codeSize = "diffCodeSize"
    }

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        click = defaults.string(forKey: Keys.click).flatMap(CardClick.init(rawValue:)) ?? .diff
        mergeMethod = defaults.string(forKey: Keys.mergeMethod).flatMap(MergeMethod.init(rawValue:)) ?? .squash
        showsWholeFile = defaults.object(forKey: Keys.showsWholeFile) as? Bool ?? true
        isSplit = defaults.bool(forKey: Keys.isSplit)
        wraps = defaults.bool(forKey: Keys.wraps)
        codeSize = Self.fit((defaults.object(forKey: Keys.codeSize) as? Double).map { CGFloat($0) } ?? AppConfig.Diff.codeSize)
        shortcuts = ShortcutMap(saved: defaults.dictionary(forKey: Keys.shortcuts) as? [String: String] ?? [:])
        reviewers = defaults.data(forKey: Keys.reviewers)
            .flatMap { try? JSONDecoder().decode([String: [ReviewerChoice]].self, from: $0) } ?? [:]
        hotKey = defaults.data(forKey: Keys.hotKey).flatMap { try? JSONDecoder().decode(HotKey.self, from: $0) } ?? .diffWindows
    }

    func changeCodeSize(by points: CGFloat) { codeSize = Self.fit(codeSize + points) }

    private static func fit(_ size: CGFloat) -> CGFloat {
        min(max(size, AppConfig.Diff.codeSizes.lowerBound), AppConfig.Diff.codeSizes.upperBound)
    }

    func toggle(_ choice: ReviewerChoice, in repo: String) {
        var picks = reviewers[repo] ?? []
        if let index = picks.firstIndex(where: { $0.id == choice.id }) { picks.remove(at: index) } else { picks.append(choice) }
        reviewers[repo] = picks.isEmpty ? nil : picks
    }

    public func key(for command: DiffCommand) -> String { shortcuts.key(for: command).text }

    @discardableResult
    public func setShortcut(_ key: KeyCombo, for command: DiffCommand) -> DiffCommand? { shortcuts.set(key, for: command) }

    public func resetShortcut(_ command: DiffCommand) { shortcuts.reset(command) }

    public func resetAllShortcuts() {
        shortcuts.resetAll()
        hotKey = .diffWindows
    }
}

extension KeyCombo {
    /// Letters follow the keyboard layout. Shift is only spelled out where
    /// it doesn't already change what's typed: "?" needs no ⇧.
    public init?(event: NSEvent) {
        self.init(
            keyCode: Int(event.keyCode), modifiers: event.modifierFlags, characters: event.charactersIgnoringModifiers
        )
    }

    init?(keyCode: Int, modifiers: NSEvent.ModifierFlags, characters: String?) {
        let named = HotKey.keyNames[keyCode]
        guard let key = named ?? characters?.uppercased(), !key.isEmpty, key != "\u{1B}" else { return nil }
        let isLetter = key.count == 1 && key.first?.isLetter == true
        self.init(
            control: modifiers.contains(.control), option: modifiers.contains(.option),
            shift: modifiers.contains(.shift) && (named != nil || isLetter), command: modifiers.contains(.command), key: key
        )
    }
}
