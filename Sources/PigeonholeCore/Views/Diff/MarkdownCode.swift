import PigeonholeDiff
import SwiftUI

/// A block of code, in your VS Code colors when it says its language.
struct MarkdownCode: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var runs: [[StyleRun]]?
    let text: String
    let language: String
    let size: CGFloat

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(colored).font(type.mono(size - 1)).fixedSize().padding(.horizontal, 14).padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.slot))
        .task(id: "\(theme.id) \(text)") {
            guard !language.isEmpty else { return }
            runs = await SyntaxHighlighter.shared.styles(for: lines, path: "code." + Self.ending(for: language), isDark: theme.isDark)
        }
    }

    private var lines: [String] { text.components(separatedBy: "\n") }

    private var colored: AttributedString {
        let lines = lines
        guard let runs, runs.count == lines.count else { return AttributedString(text) }
        let whole = NSMutableAttributedString(string: text)
        var start = 0
        for (line, styles) in zip(lines, runs) {
            var place = start
            for run in styles where place + run.length <= whole.length {
                whole.addAttribute(.foregroundColor, value: NSColor(hex: run.style.color), range: NSRange(location: place, length: run.length))
                place += run.length
            }
            start += line.utf16.count + 1
        }
        return (try? AttributedString(whole, including: \.appKit)) ?? AttributedString(text)
    }

    /// Files are how the highlighter knows a language.
    private static func ending(for language: String) -> String {
        let known = [
            "ruby": "rb", "javascript": "js", "typescript": "ts", "python": "py", "bash": "sh", "shell": "sh", "zsh": "sh", "console": "sh",
            "markdown": "md", "yml": "yaml", "rust": "rs", "golang": "go", "kotlin": "kt", "csharp": "cs", "c++": "cpp",
        ]
        return known[language.lowercased()] ?? language.lowercased()
    }
}
