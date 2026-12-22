import Foundation

/// The four formatting buttons. Pure text in and out, so they're checkable.
enum MarkdownEditing: CaseIterable {
    case bold, italic, code, list

    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .list: "list.bullet"
        }
    }

    var help: String {
        switch self {
        case .bold: "Bold (⌘B)"
        case .italic: "Italic (⌘I)"
        case .code: "Code (⌘E)"
        case .list: "List"
        }
    }

    /// What to swap in for `range`, and what to select afterwards. Pressing
    /// the same button twice puts the text back.
    func apply(to text: String, selection: NSRange) -> (range: NSRange, replacement: String, selection: NSRange) {
        let source = text as NSString
        let picked = source.substring(with: selection)
        switch self {
        case .bold: return wrap(source, selection, "**")
        case .italic: return wrap(source, selection, "_")
        case .code:
            guard picked.contains("\n") else { return wrap(source, selection, "`") }
            let block = "```\n\(picked)\n```"
            return (selection, block, NSRange(location: selection.location, length: (block as NSString).length))
        case .list:
            let lines = source.lineRange(for: selection)
            var body = source.substring(with: lines)
            let endsLine = body.hasSuffix("\n")
            if endsLine { body.removeLast() }
            let rows = body.components(separatedBy: "\n")
            let isList = rows.allSatisfy { $0.hasPrefix("- ") }
            let changed = rows.map { isList ? String($0.dropFirst(2)) : $0.hasPrefix("- ") ? $0 : "- " + $0 }.joined(separator: "\n")
            let length = (changed as NSString).length
            return (lines, changed + (endsLine ? "\n" : ""), NSRange(location: lines.location + (rows.count == 1 ? length : 0), length: rows.count == 1 ? 0 : length))
        }
    }

    private func wrap(_ source: NSString, _ selection: NSRange, _ mark: String) -> (range: NSRange, replacement: String, selection: NSRange) {
        let width = (mark as NSString).length
        let outer = NSRange(location: selection.location - width, length: selection.length + width * 2)
        if outer.location >= 0, outer.upperBound <= source.length,
           source.substring(with: outer).hasPrefix(mark), source.substring(with: outer).hasSuffix(mark) {
            return (outer, source.substring(with: selection), NSRange(location: outer.location, length: selection.length))
        }
        return (selection, mark + source.substring(with: selection) + mark, NSRange(location: selection.location + width, length: selection.length))
    }
}

/// A comment, cut into the pieces it's drawn as.
enum MarkdownBlock: Equatable {
    case paragraph(String)
    case heading(String)
    case item(String, marker: String, depth: Int)
    case quote(String)
    case code(String)
    case rule

    static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String]?
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        var fence = ""
        var isNote = false
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if code != nil {
                let end = raw.trimmingCharacters(in: .whitespaces)
                if end.hasPrefix(fence), end.allSatisfy({ $0 == fence.first }) {
                    blocks.append(.code(code!.joined(separator: "\n")))
                    code = nil
                } else {
                    code?.append(raw)
                }
                continue
            }
            // PR templates leave notes to the author that GitHub never shows.
            let line = withoutNotes(raw, isNote: &isNote)
            if line.isEmpty, !raw.isEmpty { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let mark = fenceMark(trimmed) {
                flush()
                (fence, code) = (mark, [])
                continue
            }
            if trimmed.isEmpty { flush(); continue }
            if trimmed.allSatisfy({ $0 == "-" }) && trimmed.count >= 3 { flush(); blocks.append(.rule); continue }
            if let mark = trimmed.range(of: #"^#{1,6} +"#, options: .regularExpression) {
                flush()
                blocks.append(.heading(String(trimmed[mark.upperBound...])))
            } else if let mark = trimmed.range(of: #"^([-*+]|\d+[.)]) +(\[[ xX]\] +)?"#, options: .regularExpression) {
                flush()
                let head = trimmed[mark].trimmingCharacters(in: .whitespaces)
                let marker = head.contains("[ ]") ? "☐" : head.contains("[") ? "☑" : head.first?.isNumber == true ? head : "•"
                blocks.append(.item(String(trimmed[mark.upperBound...]), marker: marker, depth: line.prefix { $0 == " " || $0 == "\t" }.count / 2))
            } else if trimmed.hasPrefix(">") {
                flush()
                let quoted = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                if case .quote(let before)? = blocks.last { blocks[blocks.count - 1] = .quote(before + "\n" + quoted) } else { blocks.append(.quote(quoted)) }
            } else {
                paragraph.append(trimmed)
            }
        }
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    /// Three or more of ` or ~. A line that closes its own backticks is
    /// inline code instead.
    private static func fenceMark(_ line: String) -> String? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let mark = line.prefix { $0 == first }
        guard mark.count >= 3, first == "~" || !line.dropFirst(mark.count).contains("`") else { return nil }
        return String(mark)
    }

    private static func withoutNotes(_ line: String, isNote: inout Bool) -> String {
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
