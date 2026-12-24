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
