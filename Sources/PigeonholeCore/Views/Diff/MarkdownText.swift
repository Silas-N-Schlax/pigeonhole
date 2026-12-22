import SwiftUI

/// A comment as GitHub would show it, near enough to read.
struct MarkdownText: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let blocks: [MarkdownBlock]

    init(_ text: String) { blocks = MarkdownBlock.parse(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let text): inline(text)
                case .heading(let text): inline(text).fontWeight(.semibold).padding(.top, 4)
                case .item(let text, let marker, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(marker).foregroundStyle(theme.dim)
                        inline(text)
                    }
                    .padding(.leading, 6 + CGFloat(min(depth, 4)) * 16)
                case .quote(let text):
                    inline(text)
                        .foregroundStyle(theme.faint)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) { Rectangle().fill(theme.line).frame(width: 2) }
                case .code(let text):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(text).font(type.mono(12)).padding(10)
                    }
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.slot))
                case .rule: theme.line.frame(height: 1).padding(.vertical, 4)
                }
            }
        }
        .font(type.ui(13))
        .lineSpacing(3)
        .foregroundStyle(theme.text)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var styled = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        for run in styled.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                styled[run.range].font = type.mono(12)
                styled[run.range].backgroundColor = theme.seg
            }
            // Anyone can comment, so a link may only go to the web or mail.
            if let link = run.link, !["http", "https", "mailto"].contains(link.scheme?.lowercased()) {
                styled[run.range].link = nil
            } else if run.link != nil { styled[run.range].foregroundColor = theme.accentSoftText }
        }
        return Text(styled)
    }
}
