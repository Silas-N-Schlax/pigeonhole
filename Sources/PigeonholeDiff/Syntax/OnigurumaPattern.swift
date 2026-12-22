import Foundation

/// Rewrites a TextMate grammar's Oniguruma pattern for ICU, the engine
/// behind NSRegularExpression. The two agree on nearly everything; this
/// covers the rest.
enum OnigurumaPattern {
    static func translated(_ source: String) -> String {
        var writer = Writer(Array(inliningCalls(in: source).unicodeScalars))
        return writer.run()
    }

    /// Whether a \G sits anywhere inside a lookahead or lookbehind.
    static func anchorsInsideLookaround(_ pattern: String) -> Bool {
        let input = Array(pattern.unicodeScalars)
        var groups: [Bool] = []
        var (index, inClass) = (0, false)
        while index < input.count {
            switch input[index] {
            case "\\":
                if index + 1 < input.count, input[index + 1] == "G", groups.last == true { return true }
                index += 1
            case "[": inClass = true
            case "]": inClass = false
            case "(" where !inClass:
                let opening = String(String.UnicodeScalarView(input[index..<min(index + 4, input.count)]))
                let looks = ["(?=", "(?!", "(?<=", "(?<!"].contains { opening.hasPrefix($0) }
                groups.append(looks || groups.last == true)
            case ")" where !inClass: _ = groups.popLast()
            default: break
            }
            index += 1
        }
        return false
    }

    private struct Writer {
        let input: [UnicodeScalar]
        var index = 0
        var output = String.UnicodeScalarView()
        var names: [String: String] = [:]
        var nameCount = 0
        var classDepth = 0
        /// One entry per open group: whether it's in a lookbehind.
        var groups: [Bool] = []
        var inLookbehind: Bool { groups.last ?? false }

        init(_ input: [UnicodeScalar]) { self.input = input }

        mutating func run() -> String {
            while index < input.count { step() }
            return String(output)
        }

        private func peek(_ offset: Int = 0) -> UnicodeScalar? {
            input.indices.contains(index + offset) ? input[index + offset] : nil
        }

        private mutating func emit(_ text: String) { output.append(contentsOf: text.unicodeScalars) }

        private mutating func step() {
            let scalar = input[index]
            switch scalar {
            case "\\": escape()
            case "[" where classDepth > 0 && peek(1) == ":":
                // [:alpha:] reads the same in both.
                while let next = peek() {
                    output.append(next)
                    index += 1
                    if next == "]" { break }
                }
            case "[":
                classDepth += 1
                output.append(scalar)
                index += 1
                if peek() == "^" { copy() }
                // A bracket right at the start stands for itself.
                if peek() == "]" {
                    emit("\\]")
                    index += 1
                }
            case "]":
                if classDepth > 0 { classDepth -= 1; output.append(scalar) } else { emit("\\]") }
                index += 1
            case " " where classDepth > 0, "#" where classDepth > 0:
                // ICU drops these from a class under (?x); Oniguruma won't.
                emit("\\" + String(scalar))
                index += 1
            case "-" where classDepth > 0 && peek(1) == "-":
                // Two in a row subtract one set from another in ICU.
                emit("\\-")
                index += 1
            case "{" where classDepth == 0 && !startsInterval(): emit("\\{"); index += 1
            case "}" where classDepth == 0: emit("\\}"); index += 1
            case "{" where classDepth == 0: interval()
            case "{", "}": emit("\\" + String(scalar)); index += 1
            case "(" where classDepth == 0 && peek(1) == "?" && peek(2) == "<" && peek(3) != "=" && peek(3) != "!":
                index += 3
                emit("(?<" + define(readName(until: ">")) + ">")
                groups.append(inLookbehind)
            case "(" where classDepth == 0:
                let looksBack = peek(1) == "?" && peek(2) == "<" && (peek(3) == "=" || peek(3) == "!")
                groups.append(inLookbehind || looksBack)
                copy()
            case ")" where classDepth == 0:
                _ = groups.popLast()
                copy()
            // ICU needs to know how far back a lookbehind can reach.
            case "*" where classDepth == 0 && inLookbehind: emit("{0,\(Self.reach)}"); index += 1
            case "+" where classDepth == 0 && inLookbehind && peek(-1) != "*" && peek(-1) != "+" && peek(-1) != "}" && peek(-1) != "?":
                emit("{1,\(Self.reach)}")
                index += 1
            default: copy()
            }
        }

        private mutating func copy() {
            output.append(input[index])
            index += 1
        }

        private mutating func escape() {
            guard let next = peek(1) else {
                emit("\\\\")
                index += 1
                return
            }
            switch next {
            case "h": emit(classDepth > 0 ? "0-9a-fA-F" : "[0-9a-fA-F]"); index += 2
            case "H": emit("[^0-9a-fA-F]"); index += 2
            case "0": emit("\\x00"); index += 2
            case "k" where peek(2) == "<":
                index += 3
                emit("\\k<" + (names[readName(until: ">")] ?? "none") + ">")
            case "p", "P", "x":
                index += 2
                guard peek() == "{" else { return emit("\\" + String(next)) }
                index += 1
                let inside = readName(until: "}")
                // \x{} can list several characters at once.
                let parts = next == "x" ? inside.split(separator: " ").map(String.init) : [Self.properties[inside] ?? inside]
                parts.forEach { emit("\\\(next){\($0)}") }
            default:
                output.append("\\")
                output.append(next)
                index += 2
            }
        }

        private func startsInterval() -> Bool {
            var cursor = index + 1
            var digits = 0
            while cursor < input.count, input[cursor].properties.numericType != nil || input[cursor] == "," {
                if input[cursor] != "," { digits += 1 }
                cursor += 1
            }
            return digits > 0 && cursor < input.count && input[cursor] == "}"
        }

        private mutating func interval() {
            let parts = readName(until: "}").dropFirst().split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { return emit("{\(parts[0])}") }
            let (low, high) = (Int(parts[0]) ?? 0, Int(parts[1]) ?? (inLookbehind ? Self.reach : nil))
            guard let high else { return emit("{\(low),}") }
            // Oniguruma takes the two in either order.
            emit("{\(min(low, high)),\(max(low, high))}")
        }

        private static let reach = 100
        private static let properties = ["Surrogate": "Cs", "Cntrl": "Cc"]

        private mutating func readName(until end: UnicodeScalar) -> String {
            var name = String.UnicodeScalarView()
            while let scalar = peek(), scalar != end {
                name.append(scalar)
                index += 1
            }
            index += 1
            return String(name)
        }

        /// ICU allows only letters and digits in a name, and each only once.
        private mutating func define(_ name: String) -> String {
            nameCount += 1
            names[name] = "g\(nameCount)n"
            return names[name]!
        }
    }

    /// `\g<name>` runs a named group again, even inside itself, which ICU
    /// can't do. Pasting the group in a few levels deep covers real code.
    private static func inliningCalls(in source: String) -> String {
        guard source.contains("\\g<") else { return source }
        let groups = namedGroups(in: source)
        var text = source
        for depth in 0..<4 {
            guard text.contains("\\g<"), text.count < 60_000 else { break }
            for (name, body) in groups {
                text = text.replacingOccurrences(of: "\\g<\(name)>", with: depth < 3 ? "(?:\(body))" : "(?:(?!))")
            }
        }
        return text
    }

    private static func namedGroups(in source: String) -> [String: String] {
        let input = Array(source)
        var found: [String: String] = [:]
        for start in input.indices where input[start] == "(" && start + 3 < input.count
            && input[start + 1] == "?" && input[start + 2] == "<" && input[start + 3] != "=" && input[start + 3] != "!" {
            guard let close = input[start...].firstIndex(of: ">") else { continue }
            var (depth, cursor, inClass) = (1, close + 1, false)
            while cursor < input.count, depth > 0 {
                switch input[cursor] {
                case "\\": cursor += 1
                case "[": inClass = true
                case "]": inClass = false
                case "(" where !inClass: depth += 1
                case ")" where !inClass: depth -= 1
                default: break
                }
                cursor += 1
            }
            guard depth == 0 else { continue }
            // Its own names would be defined twice, so they go plain.
            let body = String(input[(close + 1)..<(cursor - 1)])
                .replacingOccurrences(of: #"\(\?<(?![=!])[^>]+>"#, with: "(?:", options: .regularExpression)
            found[String(input[(start + 3)..<close])] = body
        }
        return found
    }
}

/// One pattern, with its last answer on the current line remembered: most
/// patterns match nowhere on most lines, and asking once is enough.
final class LinePattern {
    private let expression: NSRegularExpression?
    /// Used where \G can't match, which is anywhere but the anchor.
    private let unanchored: NSRegularExpression?
    private var cachedLine = -1
    private var cachedFrom = 0
    private var cached: NSTextCheckingResult?

    let usesAnchor: Bool
    private static let options: NSRegularExpression.MatchingOptions = [.withTransparentBounds, .withoutAnchoringBounds]
    /// While it can see behind where a search starts, ICU loses track of \G
    /// inside a lookaround and takes it for the start of the line.
    private let anchoredOptions: NSRegularExpression.MatchingOptions

    init(_ source: String) {
        let text = OnigurumaPattern.translated(source)
        expression = try? NSRegularExpression(pattern: text)
        usesAnchor = text.contains("\\G")
        let looksAround = OnigurumaPattern.anchorsInsideLookaround(text)
        anchoredOptions = looksAround ? [.withoutAnchoringBounds] : Self.options
        unanchored = usesAnchor
            ? try? NSRegularExpression(pattern: text.replacingOccurrences(of: "\\G", with: "(?!)"))
            : nil
    }

    var isValid: Bool { expression != nil }

    func match(in line: SyntaxLine, from start: Int, anchor: Int) -> NSTextCheckingResult? {
        let range = NSRange(location: start, length: line.length - start)
        if usesAnchor, anchor == start {
            return expression?.firstMatch(in: line.text, options: anchoredOptions, range: range)
        }
        let options = Self.options
        if cachedLine == line.serial, start >= cachedFrom {
            guard let cached else { return nil }
            if cached.range.location >= start { return cached }
        }
        cached = (usesAnchor ? unanchored : expression)?.firstMatch(in: line.text, options: options, range: range)
        (cachedLine, cachedFrom) = (line.serial, start)
        return cached
    }
}

/// A line with its newline on, as grammars expect. `serial` tells patterns
/// when their remembered answer is about some other line.
struct SyntaxLine {
    let text: String
    let length: Int
    let serial: Int
    let isFirst: Bool

    private static var nextSerial = 0
    private static let lock = NSLock()

    init(_ text: String, isFirst: Bool, length: Int? = nil) {
        // Bridged once here; each regex call would otherwise convert it.
        let bridged = (text + "\n") as NSString
        self.text = bridged as String
        self.length = length ?? bridged.length
        self.isFirst = isFirst
        Self.lock.lock()
        defer { Self.lock.unlock() }
        Self.nextSerial += 1
        serial = Self.nextSerial
    }

    /// The same line, stopping at the end of one capture.
    func cut(at end: Int) -> SyntaxLine {
        SyntaxLine(String((text as NSString).substring(to: end)), isFirst: isFirst, length: end)
    }

    func substring(_ range: NSRange) -> String {
        range.location == NSNotFound ? "" : (text as NSString).substring(with: range)
    }
}
