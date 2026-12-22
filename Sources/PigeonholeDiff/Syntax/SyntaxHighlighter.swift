import Foundation

/// Colors code with your VS Code theme and languages. An actor because the
/// grammars remember things as they go, and because a big file takes long
/// enough that it can't run on the main thread.
public actor SyntaxHighlighter {
    public static let shared = SyntaxHighlighter(EditorSetup.installed)

    let editor: EditorSetup?
    private let registry: GrammarRegistry
    private var themes: [Bool: SyntaxTheme] = [:]

    init(_ editor: EditorSetup?) {
        self.editor = editor
        registry = GrammarRegistry(editor?.grammars ?? [:])
    }

    /// One list of runs per line, or nil when there's nothing to color with.
    public func styles(for lines: [String], path: String, isDark: Bool) async -> [[StyleRun]]? {
        guard lines.count <= SyntaxLimits.lines, let theme = theme(isDark: isDark),
              let scope = editor?.scope(for: path), let grammar = registry.grammar(scope: scope) else { return nil }
        let tokenizer = Tokenizer(grammar)
        let names = scope == "source.ruby" ? RubyNames(lines) : nil
        var styled: [[StyleRun]] = []
        for (index, line) in lines.enumerated() {
            if index % 200 == 199 {
                if Task.isCancelled { return nil }
                await Task.yield()
            }
            // One minified line would hold everything else up.
            guard line.utf16.count <= SyntaxLimits.lineLength else {
                styled.append([StyleRun(length: line.utf16.count, style: SyntaxStyle(color: theme.foreground))])
                continue
            }
            var styles = autoreleasepool { Self.styles(tokenizer.tokenize(line), length: line.utf16.count, theme: theme) }
            names?.recolor(line, &styles, theme: theme)
            styled.append(Self.runs(styles))
        }
        return styled
    }

    private func theme(isDark: Bool) -> SyntaxTheme? {
        if let known = themes[isDark] { return known }
        let made = editor?.theme(isDark: isDark)
        themes[isDark] = made
        return made
    }

    private static func styles(_ tokens: [ScopedToken], length: Int, theme: SyntaxTheme) -> [(style: SyntaxStyle, isText: Bool)] {
        var styles: [(style: SyntaxStyle, isText: Bool)] = []
        styles.reserveCapacity(length)
        for (index, token) in tokens.enumerated() {
            let end = min(index + 1 < tokens.count ? tokens[index + 1].start : length, length)
            guard end > token.start else { continue }
            let style = theme.style(for: token.scopes)
            let isText = token.scopes.contains { $0.hasPrefix("string") || $0.hasPrefix("comment") }
                && !token.scopes.contains { $0.hasPrefix("meta.embedded") || $0.hasPrefix("source.ruby.embedded") }
            styles += Array(repeating: (style, isText), count: end - token.start)
        }
        return styles
    }

    private static func runs(_ styles: [(style: SyntaxStyle, isText: Bool)]) -> [StyleRun] {
        styles.reduce(into: []) { runs, next in
            if runs.last?.style == next.style {
                runs[runs.count - 1].length += 1
            } else {
                runs.append(StyleRun(length: 1, style: next.style))
            }
        }
    }
}

enum SyntaxLimits {
    static let lines = 8_000
    static let lineLength = 4_000
}

/// Ruby's grammar can't tell a local variable from a method call, so VS
/// Code gets that from the Ruby LSP. This reads it off the code: a name
/// that's assigned is a local, and one between pipes or in a def is a
/// parameter.
private struct RubyNames {
    private let locals: Set<String>
    private let parameters: Set<String>
    private static let assigned = try! NSRegularExpression(pattern: #"^\s*([a-z_]\w*) (?:\|\||&&|[-+*/])?= "#, options: .anchorsMatchLines)
    private static let taken = try! NSRegularExpression(pattern: #"(?:\bdo|\{) *\|([^|\n]+)\||\bdef [\w.]+[?!=]?\(([^)]*)\)"#)
    private static let name = try! NSRegularExpression(pattern: #"(?<![\w.:@])([a-z_]\w*)(?![\w?!(]|:(?!:))"#)

    init(_ lines: [String]) {
        let text = lines.joined(separator: "\n")
        let source = text as NSString
        let all = NSRange(location: 0, length: source.length)
        locals = Set(Self.assigned.matches(in: text, range: all).map { source.substring(with: $0.range(at: 1)) })
        parameters = Set(Self.taken.matches(in: text, range: all).flatMap { match -> [String] in
            let range = match.range(at: 1).location == NSNotFound ? match.range(at: 2) : match.range(at: 1)
            return source.substring(with: range).split(separator: ",").map {
                String($0.drop { " *&(".contains($0) }.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
            }
        })
    }

    func recolor(_ line: String, _ styles: inout [(style: SyntaxStyle, isText: Bool)], theme: SyntaxTheme) {
        guard !locals.isEmpty || !parameters.isEmpty else { return }
        let source = line as NSString
        for match in Self.name.matches(in: line, range: NSRange(location: 0, length: source.length)) {
            let word = source.substring(with: match.range)
            let style = parameters.contains(word) ? theme.parameter : locals.contains(word) ? theme.variable : nil
            guard let style, match.range.upperBound <= styles.count, !styles[match.range.location].isText else { continue }
            for index in match.range.location..<match.range.upperBound { styles[index].style = style }
        }
    }
}

/// Both versions of a file, colored by line number.
public struct FileStyles: Sendable {
    let old: [Int: [StyleRun]]
    let new: [Int: [StyleRun]]

    public func runs(for cell: DiffCell) -> [StyleRun]? {
        cell.isOld ? cell.line.old.flatMap { old[$0] } : cell.line.new.flatMap { new[$0] }
    }
}

extension SyntaxHighlighter {
    public func styles(for file: FileDiff, isDark: Bool) async -> FileStyles? {
        guard !file.isBinary else { return nil }
        var (old, new): ([DiffLine], [DiffLine]) = ([], [])
        for segment in file.segments {
            switch segment {
            case .context(let lines):
                old += lines
                new += lines
            case .change(let change):
                old += change.removed
                new += change.added
            case .gap: break
            }
        }
        let hasRemoved = file.changes.contains { !$0.removed.isEmpty }
        guard let after = await styles(for: new.map(\.text), path: file.path, isDark: isDark) else { return nil }
        let before = hasRemoved ? await styles(for: old.map(\.text), path: file.oldPath ?? file.path, isDark: isDark) ?? [] : []
        func byLine(_ lines: [DiffLine], _ runs: [[StyleRun]], _ number: (DiffLine) -> Int?) -> [Int: [StyleRun]] {
            Dictionary(zip(lines, runs).compactMap { line, runs in number(line).map { ($0, runs) } }, uniquingKeysWith: { $1 })
        }
        return FileStyles(old: byLine(old, before, \.old), new: byLine(new, after, \.new))
    }

    /// The font VS Code is set to, so the code looks the same here.
    public var fontFamilies: [String] {
        (editor?.settings["editor.fontFamily"] as? String)?.split(separator: ",")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) } ?? []
    }
}
