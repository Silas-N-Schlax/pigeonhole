import Foundation

/// "text.html - (meta.script | string)": which places in a file an injected
/// rule applies to.
struct ScopeSelector {
    let isLeft: Bool
    private let matcher: ([String]) -> Bool

    func matches(_ scopes: [String]) -> Bool { matcher(scopes) }

    /// One per comma, each with its own priority.
    static func parse(_ text: String) -> [ScopeSelector] {
        var parser = Parser(text)
        return parser.selectors()
    }

    private struct Parser {
        private var tokens: [String]
        private var index = 0

        init(_ text: String) {
            let pattern = try! NSRegularExpression(pattern: #"[LR]:|[\w.:][\w.:\-]*|[,|\-()]"#)
            let source = text as NSString
            tokens = pattern.matches(in: text, range: NSRange(location: 0, length: source.length)).map { source.substring(with: $0.range) }
        }

        private var token: String? { tokens.indices.contains(index) ? tokens[index] : nil }

        mutating func selectors() -> [ScopeSelector] {
            var found: [ScopeSelector] = []
            while token != nil {
                var isLeft = false
                if token == "L:" || token == "R:" {
                    isLeft = token == "L:"
                    index += 1
                }
                found.append(ScopeSelector(isLeft: isLeft, matcher: all()))
                guard token == "," else { break }
                index += 1
            }
            return found
        }

        private mutating func all() -> ([String]) -> Bool {
            var parts: [([String]) -> Bool] = []
            while let part = operand() { parts.append(part) }
            return { scopes in !parts.isEmpty && parts.allSatisfy { $0(scopes) } }
        }

        private mutating func either() -> ([String]) -> Bool {
            var parts = [all()]
            while token == "|" || token == "," {
                index += 1
                parts.append(all())
            }
            return { scopes in parts.contains { $0(scopes) } }
        }

        private mutating func operand() -> (([String]) -> Bool)? {
            switch token {
            case "-":
                index += 1
                guard let inner = operand() else { return nil }
                return { !inner($0) }
            case "(":
                index += 1
                let inner = either()
                if token == ")" { index += 1 }
                return inner
            case nil, ",", "|", ")": return nil
            default:
                var path: [String] = []
                while let name = token, name.first?.isLetter == true || name.first == "_" {
                    path.append(name)
                    index += 1
                }
                guard !path.isEmpty else {
                    index += 1
                    return nil
                }
                return { Self.contains(path, in: $0) }
            }
        }

        private static func contains(_ path: [String], in scopes: [String]) -> Bool {
            var rest = scopes[...]
            for name in path {
                guard let found = rest.firstIndex(where: { $0 == name || $0.hasPrefix(name + ".") }) else { return false }
                rest = rest[(found + 1)...]
            }
            return true
        }
    }
}
