import Foundation

/// A comment, cut into the pieces it's drawn as.
enum MarkdownBlock: Equatable {
    enum Callout: String { case note, tip, important, warning, caution }

    case paragraph(String)
    case heading(String, level: Int)
    case item(String, marker: String, depth: Int)
    case quote(String)
    case callout(Callout, [MarkdownBlock])
    case code(String, language: String = "")
    /// The first row is the heading.
    case table([[String]])
    case details(String, [MarkdownBlock])
    case rule

    static func parse(_ text: String) -> [MarkdownBlock] {
        var parser = MarkdownParser(text)
        return parser.parse()
    }
}

/// Reads one line at a time. Not all of Markdown, but all that people put
/// in a PR.
private struct MarkdownParser {
    private let lines: [String]
    private var index = 0
    private var blocks: [MarkdownBlock] = []
    private var paragraph: [String] = []
    private var isNote = false

    init(_ text: String) { lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") }

    mutating func parse() -> [MarkdownBlock] {
        while index < lines.count {
            let raw = lines[index]
            index += 1
            // PR templates leave notes to the author that GitHub never shows.
            let line = withoutNotes(raw)
            if line.isEmpty, !raw.isEmpty { continue }
            read(line)
        }
        flush()
        return blocks
    }

    private mutating func read(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if let mark = Self.fenceMark(trimmed) { return code(after: line, mark: mark) }
        if trimmed.isEmpty { return flush() }
        if trimmed.lowercased().hasPrefix("<details") { return details(from: line) }
        if trimmed.count >= 3, ["-", "*", "_"].contains(where: { mark in trimmed.allSatisfy { String($0) == mark } }) {
            return add(.rule)
        }
        if let mark = trimmed.range(of: #"^#{1,6} +"#, options: .regularExpression) {
            let level = trimmed[mark].filter { $0 == "#" }.count
            return add(.heading(MarkdownHTML.tidy(String(trimmed[mark.upperBound...])), level: level))
        }
        if let heading = trimmed.wholeMatch(of: #/(?i)<h([1-6])[^>]*>(.*?)<\/h[1-6]>/#) {
            return add(.heading(MarkdownHTML.tidy(String(heading.2)), level: Int(heading.1) ?? 2))
        }
        if let mark = trimmed.range(of: #"^([-*+]|\d+[.)]) +(\[[ xX]\] +)?"#, options: .regularExpression) {
            let head = trimmed[mark].trimmingCharacters(in: .whitespaces)
            let marker = head.contains("[ ]") ? "☐" : head.contains("[") ? "☑" : head.first?.isNumber == true ? head : "•"
            return add(.item(MarkdownHTML.tidy(String(trimmed[mark.upperBound...])), marker: marker, depth: line.prefix { $0 == " " || $0 == "\t" }.count / 2))
        }
        if trimmed.hasPrefix(">") { return quote(from: trimmed) }
        if let table = table(from: trimmed) { return add(.table(table)) }
        // Carries on the item above, unless a blank line came between.
        if paragraph.isEmpty, index > 1, !lines[index - 2].trimmingCharacters(in: .whitespaces).isEmpty,
           case .item(let text, let marker, let depth)? = blocks.last {
            blocks[blocks.count - 1] = .item(text + "\n" + MarkdownHTML.tidy(trimmed), marker: marker, depth: depth)
            return
        }
        let text = MarkdownHTML.tidy(trimmed)
        // A line of nothing but layout tags leaves nothing to show.
        if !text.trimmingCharacters(in: .whitespaces).isEmpty { paragraph.append(text) }
    }

    private mutating func add(_ block: MarkdownBlock) {
        flush()
        blocks.append(block)
    }

    private mutating func flush() {
        if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
        paragraph = []
    }

    // MARK: - Pieces that take several lines

    private mutating func code(after line: String, mark: String) {
        let indent = line.prefix { $0 == " " }.count
        let language = line.trimmingCharacters(in: .whitespaces).dropFirst(mark.count).split(whereSeparator: { " {,".contains($0) }).first.map(String.init) ?? ""
        var body: [String] = []
        while index < lines.count {
            let raw = lines[index]
            index += 1
            let end = raw.trimmingCharacters(in: .whitespaces)
            if end.hasPrefix(mark), end.allSatisfy({ $0 == mark.first }) { break }
            // A block inside a list is pushed in along with its item.
            body.append(String(raw.dropFirst(min(indent, raw.prefix { $0 == " " }.count))))
        }
        add(.code(body.joined(separator: "\n"), language: language))
    }

    private mutating func quote(from first: String) {
        func inside(_ line: String) -> String {
            let rest = line.dropFirst()
            return String(rest.first == " " ? rest.dropFirst() : rest)
        }
        var quoted = [inside(first)]
        while index < lines.count {
            let next = lines[index].trimmingCharacters(in: .whitespaces)
            guard next.hasPrefix(">") else { break }
            quoted.append(inside(next))
            index += 1
        }
        if let kind = quoted[0].trimmingCharacters(in: .whitespaces).wholeMatch(of: #/\[!(\w+)\]/#), let callout = MarkdownBlock.Callout(rawValue: kind.1.lowercased()) {
            return add(.callout(callout, MarkdownBlock.parse(quoted.dropFirst().joined(separator: "\n"))))
        }
        add(.quote(quoted.map { MarkdownHTML.tidy($0.trimmingCharacters(in: .whitespaces)) }.joined(separator: "\n")))
    }

    private mutating func details(from first: String) {
        var (depth, body) = (0, [String]())
        func change(_ line: String) -> Int {
            let line = line.lowercased()
            return line.components(separatedBy: "<details").count - line.components(separatedBy: "</details>").count
        }
        depth += change(first)
        body.append(first)
        while depth > 0, index < lines.count {
            depth += change(lines[index])
            body.append(lines[index])
            index += 1
        }
        var text = body.joined(separator: "\n")
        if let open = text.firstRange(of: #/(?i)^\s*<details[^>]*>/#) { text.removeSubrange(open) }
        if let close = text.range(of: "</details>", options: [.caseInsensitive, .backwards]) { text.removeSubrange(close) }
        var title = "Details"
        if let summary = text.firstMatch(of: #/(?is)<summary[^>]*>(.*?)<\/summary>/#) {
            title = MarkdownHTML.tidy(String(summary.1).trimmingCharacters(in: .whitespacesAndNewlines))
            text.removeSubrange(summary.range)
        }
        add(.details(title, MarkdownBlock.parse(text)))
    }

    private mutating func table(from first: String) -> [[String]]? {
        guard first.contains("|"), index < lines.count else { return nil }
        let divider = lines[index].trimmingCharacters(in: .whitespaces)
        guard divider.contains("-"), divider.contains("|"), divider.wholeMatch(of: #/[|:\-\s]+/#) != nil else { return nil }
        let head = Self.cells(first)
        guard head.count == Self.cells(divider).count else { return nil }
        index += 1
        var rows = [head]
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            guard line.contains("|") else { break }
            let cells = Self.cells(line)
            rows.append(head.indices.map { cells.indices.contains($0) ? cells[$0] : "" })
            index += 1
        }
        return rows
    }

    /// Splits on the bars, though not one in code or behind a backslash.
    private static func cells(_ line: String) -> [String] {
        var (cells, cell, isCode, isEscaped) = ([String](), "", false, false)
        for character in line {
            if character == "|", !isCode, !isEscaped {
                cells.append(cell)
                cell = ""
            } else {
                if character == "|", isEscaped { cell.removeLast() }
                if character == "`", !isEscaped { isCode.toggle() }
                cell.append(character)
            }
            isEscaped = character == "\\" && !isEscaped
        }
        cells.append(cell)
        cells = cells.map { $0.trimmingCharacters(in: .whitespaces) }
        if line.hasPrefix("|") { cells.removeFirst() }
        if line.hasSuffix("|"), cells.last?.isEmpty == true { cells.removeLast() }
        return cells.map(MarkdownHTML.tidy)
    }

    /// Three or more of ` or ~. A line that closes its own backticks is
    /// inline code instead.
    private static func fenceMark(_ line: String) -> String? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let mark = line.prefix { $0 == first }
        guard mark.count >= 3, first == "~" || !line.dropFirst(mark.count).contains("`") else { return nil }
        return String(mark)
    }

    private mutating func withoutNotes(_ line: String) -> String {
        var (rest, kept) = (Substring(line), "")
        while true {
            if isNote {
                guard let end = rest.range(of: "-->") else { return kept }
                rest = rest[end.upperBound...]
                isNote = false
            }
            guard let start = rest.range(of: "<!--") else { return kept + rest }
            kept += rest[..<start.lowerBound]
            guard kept.filter({ $0 == "`" }).count.isMultiple(of: 2) else {
                kept += "<!--"
                rest = rest[start.upperBound...]
                continue
            }
            rest = rest[start.upperBound...]
            isNote = true
        }
    }
}

/// The bits of HTML people mix in, turned back into Markdown.
enum MarkdownHTML {
    static func tidy(_ line: String) -> String {
        guard line.contains("<") else { return line }
        // Every other piece sits between backticks, where tags are just text.
        return line.components(separatedBy: "`").enumerated().map { $0.isMultiple(of: 2) ? tidied($1) : $1 }.joined(separator: "`")
    }

    private static func tidied(_ text: String) -> String {
        text.replacing(#/(?i)<br\s*\/?>/#, with: "\n")
            .replacing(#/(?i)<a\s[^>]*?href="([^"]+)"[^>]*>(.*?)<\/a>/#) { "[\($0.2)](\($0.1))" }
            .replacing(#/(?i)<\/?(?:b|strong)>/#, with: "**")
            .replacing(#/(?i)<\/?(?:i|em)>/#, with: "_")
            .replacing(#/(?i)<\/?(?:code|kbd|samp|tt)>/#, with: "`")
            .replacing(#/(?i)<\/?(?:p|div|span|sub|sup|center|picture|source|ins|u|small|font|table|thead|tbody|tr|td|th|ul|ol|li|summary|details)(?:\s[^>]*)?>/#, with: "")
    }
}

/// Words, or a picture among them.
enum MarkdownPiece: Equatable {
    case text(String)
    case image(alt: String, source: String, link: String?)

    static func split(_ text: String) -> [MarkdownPiece] {
        guard text.contains("![") || text.lowercased().contains("<img") else { return [.text(text)] }
        var (pieces, rest) = ([MarkdownPiece](), Substring(text))
        func add(_ words: Substring) {
            let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty { pieces.append(.text(words)) }
        }
        while let match = rest.firstMatch(of: #/(?i)\[!\[([^\]]*)\]\(([^)\s]+)[^)]*\)\]\(([^)\s]+)[^)]*\)|!\[([^\]]*)\]\(([^)\s]+)[^)]*\)|<img\s[^>]*>/#) {
            // Shown as code, so it's about a picture and isn't one.
            guard rest[..<match.range.lowerBound].filter({ $0 == "`" }).count.isMultiple(of: 2) else { break }
            add(rest[..<match.range.lowerBound])
            if let source = match.2 {
                pieces.append(.image(alt: String(match.1 ?? ""), source: String(source), link: match.3.map(String.init)))
            } else if let source = match.5 {
                pieces.append(.image(alt: String(match.4 ?? ""), source: String(source), link: nil))
            } else if let source = match.0.firstMatch(of: #/(?i)\ssrc=["']([^"']+)["']/#) {
                let alt = match.0.firstMatch(of: #/(?i)\salt=["']([^"']*)["']/#).map { String($0.1) } ?? ""
                pieces.append(.image(alt: alt, source: String(source.1), link: nil))
            }
            rest = rest[match.range.upperBound...]
        }
        add(rest)
        return pieces
    }
}

/// Where GitHub serves each picture from. A private repo's need the signed
/// address only its own HTML has, and everyone else's come through GitHub,
/// so opening a PR never tells a stranger's server you did.
struct ImageLinks: Equatable, Sendable {
    private var served: [String: URL] = [:]

    init() {}

    init(_ body: String, html: String) {
        guard html.contains("<img") else { return }
        let written = MarkdownBlock.parse(body).flatMap(Self.sources)
        let shown = html.matches(of: #/<img\s[^>]*>/#).filter { !$0.0.contains("class=\"emoji") }.compactMap { tag in
            tag.0.firstMatch(of: #/\ssrc="([^"]+)"/#).map { String($0.1).replacingOccurrences(of: "&amp;", with: "&") }
        }
        // Off by one and every picture after it would be the wrong one.
        guard written.count == shown.count else { return }
        for (source, address) in zip(written, shown) { served[source] = URL(string: address) }
    }

    /// Signed again on every fetch, which doesn't make it a new comment.
    static func == (lhs: ImageLinks, rhs: ImageLinks) -> Bool { true }

    func url(for source: String) -> URL? {
        guard let url = served[source] ?? URL(string: source), url.scheme == "https", let host = url.host?.lowercased() else { return nil }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com") || host.hasSuffix(".githubassets.com") ? url : nil
    }

    private static func sources(_ block: MarkdownBlock) -> [String] {
        func inside(_ text: String) -> [String] {
            MarkdownPiece.split(text).compactMap { if case .image(_, let source, _) = $0 { source } else { nil } }
        }
        return switch block {
        case .paragraph(let text), .heading(let text, _), .item(let text, _, _), .quote(let text): inside(text)
        case .table(let rows): rows.flatMap { $0.flatMap(inside) }
        case .details(let title, let blocks): inside(title) + blocks.flatMap(sources)
        case .callout(_, let blocks): blocks.flatMap(sources)
        case .code, .rule: []
        }
    }
}
