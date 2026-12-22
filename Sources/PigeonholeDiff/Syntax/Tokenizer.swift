import Foundation

struct ScopedToken {
    let start: Int
    let scopes: [String]
}

/// Walks a file line by line the way VS Code does, so the same grammar
/// gives the same scopes.
final class Tokenizer {
    private final class Frame {
        let parent: Frame?
        let rule: GrammarRule
        /// The end or while pattern, with the opening match filled in.
        let closing: LinePattern?
        let nameScopes: [String]
        let contentScopes: [String]
        /// Where on this line it opened, or -1 if on an earlier one.
        var enteredAt: Int
        var anchorAtEntry: Int

        init(parent: Frame?, rule: GrammarRule, closing: LinePattern?, nameScopes: [String], contentScopes: [String], enteredAt: Int, anchorAtEntry: Int) {
            self.parent = parent
            self.rule = rule
            self.closing = closing
            self.nameScopes = nameScopes
            self.contentScopes = contentScopes
            self.enteredAt = enteredAt
            self.anchorAtEntry = anchorAtEntry
        }

        func resetForNewLine() {
            var frame: Frame? = self
            while let current = frame {
                current.enteredAt = -1
                current.anchorAtEntry = -1
                frame = current.parent
            }
        }

        var bottomUp: [Frame] {
            var frames: [Frame] = []
            var frame: Frame? = self
            while let current = frame {
                frames.append(current)
                frame = current.parent
            }
            return frames.reversed()
        }
    }

    private let grammar: Grammar
    private var stack: Frame
    private var isFirstLine = true
    private var closings: [String: LinePattern] = [:]

    init(_ grammar: Grammar) {
        self.grammar = grammar
        stack = Frame(
            parent: nil, rule: grammar.root, closing: nil, nameScopes: [grammar.scopeName],
            contentScopes: [grammar.scopeName], enteredAt: -1, anchorAtEntry: -1
        )
    }

    func tokenize(_ text: String) -> [ScopedToken] {
        let line = SyntaxLine(text, isFirst: isFirstLine)
        stack.resetForNewLine()
        var output = Output()
        stack = scan(line, from: 0, stack: stack, checksWhile: true, into: &output)
        isFirstLine = false
        return output.tokens
    }

    private struct Output {
        var tokens: [ScopedToken] = []
        var last = 0

        mutating func produce(_ scopes: [String], upTo end: Int) {
            guard end > last else { return }
            tokens.append(ScopedToken(start: last, scopes: scopes))
            last = end
        }
    }

    private enum Hit {
        case close(NSTextCheckingResult)
        case rule(GrammarRule, NSTextCheckingResult)

        var start: Int {
            switch self {
            case .close(let match), .rule(_, let match): match.range.location
            }
        }
    }

    private func scan(_ line: SyntaxLine, from start: Int, stack initial: Frame, checksWhile: Bool, into output: inout Output) -> Frame {
        var stack = initial
        var position = start
        var anchor = -1

        if checksWhile {
            anchor = stack.enteredAt == 0 ? 0 : -1
            for frame in stack.bottomUp {
                guard case .beginWhile = frame.rule.kind else { continue }
                guard let match = frame.closing?.match(in: line, from: position, anchor: anchor) else {
                    stack = frame.parent ?? frame
                    break
                }
                output.produce(frame.contentScopes, upTo: match.range.location)
                capture(match, rules: frame.rule.endCaptures, scopes: frame.contentScopes, stack: frame, line: line, into: &output)
                output.produce(frame.contentScopes, upTo: match.range.upperBound)
                anchor = match.range.upperBound
                position = max(position, match.range.upperBound)
            }
        }

        while position <= line.length {
            guard let hit = nextHit(in: line, from: position, anchor: anchor, stack: stack) else { break }
            switch hit {
            case .close(let match):
                output.produce(stack.contentScopes, upTo: match.range.location)
                capture(match, rules: stack.rule.endCaptures, scopes: stack.nameScopes, stack: stack, line: line, into: &output)
                output.produce(stack.nameScopes, upTo: match.range.upperBound)
                let popped = stack
                stack = popped.parent ?? popped
                anchor = popped.anchorAtEntry
                if match.range.upperBound <= position, popped.enteredAt == position {
                    // Opened and closed on nothing, which would repeat forever.
                    output.produce(popped.contentScopes, upTo: line.length)
                    return popped
                }
                position = max(position, match.range.upperBound)

            case .rule(let rule, let match):
                let advanced = match.range.upperBound > position
                output.produce(stack.contentScopes, upTo: match.range.location)
                let nameScopes = stack.contentScopes + scopes(rule.name, match, line)
                switch rule.kind {
                case .group: return stack
                case .match:
                    capture(match, rules: rule.captures, scopes: nameScopes, stack: stack, line: line, into: &output)
                    output.produce(nameScopes, upTo: match.range.upperBound)
                    if !advanced {
                        output.produce(stack.contentScopes, upTo: line.length)
                        return stack.parent ?? stack
                    }
                case .beginEnd(_, let closing, _), .beginWhile(_, let closing):
                    capture(match, rules: rule.captures, scopes: nameScopes, stack: stack, line: line, into: &output)
                    output.produce(nameScopes, upTo: match.range.upperBound)
                    let pushed = Frame(
                        parent: stack, rule: rule, closing: pattern(closing, filledFrom: match, line),
                        nameScopes: nameScopes, contentScopes: nameScopes + scopes(rule.contentName, match, line),
                        enteredAt: position, anchorAtEntry: anchor
                    )
                    anchor = match.range.upperBound
                    if !advanced, isRepeat(of: rule, on: stack, at: position) {
                        output.produce(stack.contentScopes, upTo: line.length)
                        return stack
                    }
                    stack = pushed
                }
                position = max(position, match.range.upperBound)
            }
        }
        output.produce(stack.contentScopes, upTo: line.length)
        return stack
    }

    private func isRepeat(of rule: GrammarRule, on stack: Frame, at position: Int) -> Bool {
        var frame: Frame? = stack
        while let current = frame, current.enteredAt == position {
            if current.rule === rule { return true }
            frame = current.parent
        }
        return false
    }

    /// The earliest match wins, and the first listed breaks a tie.
    private func nextHit(in line: SyntaxLine, from start: Int, anchor: Int, stack: Frame) -> Hit? {
        var best: Hit?
        func offer(_ match: NSTextCheckingResult?, _ make: (NSTextCheckingResult) -> Hit) {
            guard let match, best == nil || match.range.location < best!.start else { return }
            best = make(match)
        }
        var endLast = false
        var closes = false
        if case .beginEnd(_, _, let last) = stack.rule.kind { (closes, endLast) = (true, last) }
        if closes, !endLast { offer(stack.closing?.match(in: line, from: start, anchor: anchor)) { .close($0) } }
        for rule in stack.rule.patterns(base: grammar) {
            if best?.start == start { break }
            offer(rule.opening?.match(in: line, from: start, anchor: anchor)) { .rule(rule, $0) }
        }
        if closes, endLast { offer(stack.closing?.match(in: line, from: start, anchor: anchor)) { .close($0) } }

        for injection in grammar.injections where injection.selector.matches(stack.contentScopes) {
            for rule in injection.rule.patterns(base: grammar) {
                guard let match = rule.opening?.match(in: line, from: start, anchor: anchor) else { continue }
                let current = best?.start ?? Int.max
                if match.range.location < current || (injection.selector.isLeft && match.range.location == current) {
                    best = .rule(rule, match)
                }
            }
        }
        return best
    }

    private func capture(
        _ match: NSTextCheckingResult, rules: [Int: GrammarRule], scopes base: [String],
        stack: Frame, line: SyntaxLine, into output: inout Output
    ) {
        guard !rules.isEmpty else { return }
        var open: [(scopes: [String], end: Int)] = []
        for index in 0..<match.numberOfRanges {
            guard let rule = rules[index] else { continue }
            let range = match.range(at: index)
            guard range.location != NSNotFound, range.length > 0 else { continue }
            if range.location >= match.range.upperBound { break }
            while let last = open.last, last.end <= range.location {
                output.produce(last.scopes, upTo: last.end)
                open.removeLast()
            }
            output.produce(open.last?.scopes ?? base, upTo: range.location)
            let named = (open.last?.scopes ?? base) + self.scopes(rule.name, match, line)
            if rule.hasPatterns {
                let content = named + self.scopes(rule.contentName, match, line)
                let frame = Frame(
                    parent: stack, rule: rule, closing: nil, nameScopes: named, contentScopes: content,
                    enteredAt: range.location, anchorAtEntry: -1
                )
                _ = scan(line.cut(at: range.upperBound), from: range.location, stack: frame, checksWhile: false, into: &output)
                continue
            }
            if named.count > (open.last?.scopes ?? base).count { open.append((named, range.upperBound)) }
        }
        while let last = open.popLast() { output.produce(last.scopes, upTo: last.end) }
    }

    /// A name can hold several scopes, and refer to what was matched.
    private func scopes(_ name: String?, _ match: NSTextCheckingResult, _ line: SyntaxLine) -> [String] {
        guard let name else { return [] }
        guard name.contains("$") else { return name.split(separator: " ").map(String.init) }
        var text = ""
        var rest = Substring(name)
        while let dollar = rest.firstIndex(of: "$") {
            text += rest[..<dollar]
            rest = rest[rest.index(after: dollar)...]
            let braced = rest.first == "{"
            if braced { rest = rest.dropFirst() }
            let digits = rest.prefix(while: \.isNumber)
            rest = rest.dropFirst(digits.count)
            var command = Substring()
            if braced, let close = rest.firstIndex(of: "}") {
                command = rest[..<close]
                rest = rest[rest.index(after: close)...]
            }
            guard let number = Int(digits), number < match.numberOfRanges else { continue }
            var value = Substring(line.substring(match.range(at: number)))
            // A leading dot would make an empty scope.
            while value.first == "." { value = value.dropFirst() }
            text += command.contains("downcase") ? value.lowercased() : command.contains("upcase") ? value.uppercased() : String(value)
        }
        return (text + rest).split(separator: " ").map(String.init)
    }

    /// `\1` in an end pattern means what the begin pattern captured.
    private func pattern(_ source: String, filledFrom match: NSTextCheckingResult, _ line: SyntaxLine) -> LinePattern {
        var text = source
        if source.range(of: #"\\\d"#, options: .regularExpression) != nil {
            text = ""
            var characters = Array(source)[...]
            while let character = characters.popFirst() {
                guard character == "\\", let next = characters.first else {
                    text.append(character)
                    continue
                }
                guard next.isASCII, next.isNumber else {
                    text += ["\\", characters.removeFirst()]
                    continue
                }
                var digits = ""
                while let digit = characters.first, digit.isASCII, digit.isNumber { digits.append(characters.removeFirst()) }
                if let number = Int(digits), number < match.numberOfRanges {
                    text += NSRegularExpression.escapedPattern(for: line.substring(match.range(at: number)))
                }
            }
        }
        if let known = closings[text] { return known }
        let made = LinePattern(text)
        closings[text] = made
        return made
    }
}
