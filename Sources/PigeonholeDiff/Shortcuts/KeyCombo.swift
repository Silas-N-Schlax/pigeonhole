import Foundation

/// A key with its modifiers, written the way menus print it: "⌥⌘S".
public struct KeyCombo: Hashable, Codable, Sendable, CustomStringConvertible {
    public let text: String

    public init(_ text: String) { self.text = text }

    public init(control: Bool = false, option: Bool = false, shift: Bool = false, command: Bool = false, key: String) {
        text = (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + key
    }

    public var description: String { text }

    /// Holding one of these can't be typing, so it works in a text box.
    public var isStrong: Bool { text.count > 1 && text.contains { "⌃⌥⌘".contains($0) } }

    public init(from decoder: Decoder) throws { text = try decoder.singleValueContainer().decode(String.self) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}
