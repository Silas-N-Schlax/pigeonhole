import Foundation

public struct SyntaxStyle: Hashable, Sendable {
    public var color: UInt32
    public var isItalic = false
    public var isBold = false
}

/// A stretch of a line in one style. Lengths count UTF-16 units, as
/// NSAttributedString does.
public struct StyleRun: Equatable, Sendable {
    public var length: Int
    public let style: SyntaxStyle
}

/// A VS Code color theme, asked what color a scope is.
final class SyntaxTheme {
    private struct Rule {
        let scope: String
        let parents: [String]
        let color: UInt32?
        let fontStyle: String?
        let order: Int
    }

    let foreground: UInt32
    private var rules: [Rule] = []
    private var cache: [[String]: SyntaxStyle] = [:]
    private(set) var variable: SyntaxStyle?
    private(set) var parameter: SyntaxStyle?

    init(foreground: UInt32, tokenColors: [[String: Any]], semantic: [String: Any] = [:]) {
        var foreground = foreground
        for entry in tokenColors {
            guard let settings = entry["settings"] as? [String: Any] else { continue }
            let color = (settings["foreground"] as? String).flatMap(Self.color)
            let fontStyle = settings["fontStyle"] as? String
            let scopes = (entry["scope"] as? [String]) ?? (entry["scope"] as? String)?.components(separatedBy: ",")
            guard let scopes else {
                foreground = color ?? foreground
                continue
            }
            for scope in scopes {
                var path = scope.split(separator: " ").map(String.init).filter { $0 != ">" }
                guard let last = path.popLast() else { continue }
                rules.append(Rule(scope: last, parents: path, color: color, fontStyle: fontStyle, order: rules.count))
            }
        }
        self.foreground = foreground
        // Most specific first, and the later of two equals wins.
        rules.sort { one, other in
            let depths = (one.scope.split(separator: ".").count, other.scope.split(separator: ".").count)
            if depths.0 != depths.1 { return depths.0 > depths.1 }
            if one.parents.count != other.parents.count { return one.parents.count > other.parents.count }
            let lengths = (one.parents.joined().count, other.parents.joined().count)
            if lengths.0 != lengths.1 { return lengths.0 > lengths.1 }
            return one.order > other.order
        }
        let named = (semantic["variable"] as? [String: Any])?["foreground"] as? String ?? semantic["variable"] as? String
        variable = named.flatMap(Self.color).map { SyntaxStyle(color: $0) } ?? exact("variable")
        parameter = exact("variable.parameter")
    }

    private func exact(_ scope: String) -> SyntaxStyle? {
        guard let rule = rules.first(where: { $0.scope == scope && $0.parents.isEmpty }), let color = rule.color else { return nil }
        return SyntaxStyle(color: color, isItalic: rule.fontStyle?.contains("italic") ?? false, isBold: rule.fontStyle?.contains("bold") ?? false)
    }

    /// Each scope down the path can change the color or the font style, and
    /// whatever it doesn't mention carries on from the one above.
    func style(for scopes: [String]) -> SyntaxStyle {
        if let known = cache[scopes] { return known }
        guard let scope = scopes.last else { return SyntaxStyle(color: foreground) }
        let above = Array(scopes.dropLast())
        var style = style(for: above)
        let matching = rules.lazy.filter { Self.matches(scope, $0.scope) && Self.contains($0.parents, in: above) }
        if let color = matching.compactMap(\.color).first { style.color = color }
        if let font = matching.compactMap(\.fontStyle).first {
            style.isItalic = font.contains("italic")
            style.isBold = font.contains("bold")
        }
        cache[scopes] = style
        return style
    }

    private static func matches(_ scope: String, _ selector: String) -> Bool {
        scope == selector || (scope.hasPrefix(selector) && scope.utf8.dropFirst(selector.utf8.count).first == UInt8(ascii: "."))
    }

    private static func contains(_ parents: [String], in scopes: [String]) -> Bool {
        var rest = scopes[...]
        for parent in parents {
            guard let found = rest.firstIndex(where: { matches($0, parent) }) else { return false }
            rest = rest[(found + 1)...]
        }
        return true
    }

    /// "#abc", "#aabbcc" or "#aabbccdd", whose transparency is dropped.
    static func color(_ hex: String) -> UInt32? {
        var digits = hex.trimmingCharacters(in: .whitespaces).dropFirst(hex.hasPrefix("#") ? 1 : 0).map(String.init)
        if digits.count == 3 || digits.count == 4 { digits = digits.prefix(3).flatMap { [$0, $0] } }
        return digits.count >= 6 ? UInt32(digits.prefix(6).joined(), radix: 16) : nil
    }
}
