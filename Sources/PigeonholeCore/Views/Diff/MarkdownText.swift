import SwiftUI

/// A comment as GitHub would show it, set to be read.
struct MarkdownText: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let blocks: [MarkdownBlock]
    var images = ImageLinks()
    var size: CGFloat = 13

    init(_ text: String, images: ImageLinks = ImageLinks(), size: CGFloat = 13) {
        self.init(MarkdownBlock.parse(text), images: images, size: size)
    }

    init(_ blocks: [MarkdownBlock], images: ImageLinks, size: CGFloat) {
        self.blocks = blocks
        self.images = images
        self.size = size
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                view(block).padding(.top, index == 0 ? 0 : space(before: block, after: blocks[index - 1]))
            }
        }
        .font(type.ui(size))
        .lineSpacing(size * 0.3)
        .foregroundStyle(theme.text)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A heading sits closer to what it's about than to what came before.
    private func space(before block: MarkdownBlock, after last: MarkdownBlock) -> CGFloat {
        switch (last, block) {
        case (_, .heading(_, let level)): size * (level < 3 ? 1.75 : 1.3)
        case (.heading, _): size * 0.5
        case (.item, .item): size * 0.4
        case (.paragraph, .item): size * 0.5
        case (_, .rule), (.rule, _): size * 1.2
        default: size * 0.9
        }
    }

    @ViewBuilder private func view(_ block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let text): MarkdownRun(text: text, images: images, size: size)
        case .heading(let text, let level):
            MarkdownRun(text: text, images: images, size: size)
                .font(type.ui(size + [5, 3, 1][min(level, 3) - 1], .semibold))
                .accessibilityAddTraits(.isHeader)
        case .item(let text, let marker, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                MarkdownMarker(marker: marker, size: size)
                MarkdownRun(text: text, images: images, size: size)
            }
            .padding(.leading, CGFloat(min(depth, 5)) * 20)
        case .quote(let text):
            MarkdownRun(text: text, images: images, size: size)
                .foregroundStyle(theme.dim)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.slot))
        case .callout(let kind, let blocks): MarkdownCallout(kind: kind, blocks: blocks, images: images, size: size)
        case .code(let text, let language): MarkdownCode(text: text, language: language, size: size)
        case .table(let rows): MarkdownTable(rows: rows, images: images, size: size)
        case .details(let title, let blocks): MarkdownDetails(title: title, blocks: blocks, images: images, size: size)
        case .rule: theme.line.frame(height: 1)
        }
    }
}

/// A line's worth of words, with any pictures drawn between them.
struct MarkdownRun: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let text: String
    let images: ImageLinks
    let size: CGFloat

    private struct Picture: Hashable { let alt, source: String; let link: String? }
    private enum Group { case text(String), pictures([Picture]) }

    var body: some View {
        let groups = groups
        if case .text(let text)? = groups.first, groups.count == 1 { words(text) } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    switch group {
                    case .text(let text): words(text)
                    case .pictures(let pictures):
                        FlowLayout(spacing: 6, shrinks: true) {
                            ForEach(Array(pictures.enumerated()), id: \.offset) { _, picture in
                                RemoteImage(alt: picture.alt, url: images.url(for: picture.source), link: URL(string: picture.link ?? picture.source))
                            }
                        }
                    }
                }
            }
        }
    }

    private var groups: [Group] {
        MarkdownPiece.split(text).reduce(into: []) { groups, piece in
            switch piece {
            case .text(let text): groups.append(.text(text))
            case .image(let alt, let source, let link):
                let picture = Picture(alt: alt, source: source, link: link)
                if case .pictures(let before)? = groups.last { groups[groups.count - 1] = .pictures(before + [picture]) } else { groups.append(.pictures([picture])) }
            }
        }
    }

    private func words(_ text: String) -> some View {
        let pieces = EmojiPiece.split(styled(text))
        return pieces.reduce(Text("")) { $0 + show($1) }
            .fixedSize(horizontal: false, vertical: true)
            .onAppear {
                for case .picture(let name) in pieces {
                    if let url = EmojiPiece.url(for: name) { ImageStore.shared.load(url) }
                }
            }
    }

    private func show(_ piece: EmojiPiece<AttributedString>) -> Text {
        switch piece {
        case .text(let words): return Text(words)
        case .picture(let name):
            // Its name stands in until the picture's here, or if it never is.
            guard let url = EmojiPiece.url(for: name), case .ready(let image)? = ImageStore.shared.entries[ImageStore.key(url)],
                  let small = image.copy() as? NSImage else { return Text(verbatim: ":\(name):") }
            let height = (size * 1.45).rounded()
            small.size = CGSize(width: height * image.size.width / image.size.height, height: height)
            small.accessibilityDescription = name
            return Text(Image(nsImage: small)).baselineOffset(-size * 0.3)
        }
    }

    private func styled(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var styled = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        linkAddresses(in: &styled)
        for run in styled.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                styled[run.range].font = type.mono(size - 1)
                styled[run.range].backgroundColor = theme.seg
            }
            // Anyone can comment, so a link may only go to the web or mail.
            if let link = run.link, !["http", "https", "mailto"].contains(link.scheme?.lowercased()) {
                styled[run.range].link = nil
            } else if run.link != nil { styled[run.range].foregroundColor = theme.accentSoftText }
        }
        return styled
    }

    private static let addresses = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// An address on its own is a link on GitHub too.
    private func linkAddresses(in styled: inout AttributedString) {
        let plain = String(styled.characters)
        guard plain.contains("://"), let detector = Self.addresses else { return }
        for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let url = match.url, let found = Range(match.range, in: plain) else { continue }
            let start = styled.characters.index(styled.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: found.lowerBound))
            let end = styled.characters.index(start, offsetBy: plain.distance(from: found.lowerBound, to: found.upperBound))
            let isTaken = styled[start..<end].runs.contains { $0.link != nil || $0.inlinePresentationIntent?.contains(.code) == true }
            if !isTaken { styled[start..<end].link = url }
        }
    }
}

private struct MarkdownMarker: View {
    @Environment(\.theme) private var theme
    let marker: String
    let size: CGFloat

    var body: some View {
        switch marker {
        case "☑", "☐":
            let isDone = marker == "☑"
            let shape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.62, weight: .heavy))
                .foregroundStyle(isDone ? theme.window : .clear)
                .frame(width: size + 2, height: size + 2)
                .background(shape.fill(isDone ? theme.good : .clear))
                .overlay(shape.strokeBorder(isDone ? .clear : theme.faint, lineWidth: 1.5))
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                .accessibilityLabel(isDone ? "Done" : "To do")
        case "•": Circle().fill(theme.faint).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + size * 0.22 }.frame(width: 12)
        default: Text(marker).foregroundStyle(theme.faint).monospacedDigit().frame(minWidth: 12, alignment: .trailing)
        }
    }
}

private struct MarkdownCallout: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let kind: MarkdownBlock.Callout
    let blocks: [MarkdownBlock]
    let images: ImageLinks
    let size: CGFloat

    var body: some View {
        let (slot, symbol) = switch kind {
        case .note: (5, "info.circle")
        case .tip: (3, "lightbulb")
        case .important: (6, "exclamationmark.bubble")
        case .warning: (2, "exclamationmark.triangle")
        case .caution: (0, "exclamationmark.octagon")
        }
        VStack(alignment: .leading, spacing: 5) {
            Label(kind.rawValue.capitalized, systemImage: symbol).font(type.ui(size - 0.5, .semibold)).foregroundStyle(theme.tag(slot).text)
            MarkdownText(blocks, images: images, size: size)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.tag(slot).fill))
    }
}

private struct MarkdownDetails: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var isOpen = false
    let title: String
    let blocks: [MarkdownBlock]
    let images: ImageLinks
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 9) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.faint).rotationEffect(.degrees(isOpen ? 90 : 0))
                    MarkdownRun(text: title, images: images, size: size).font(type.ui(size, .medium))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen { MarkdownText(blocks, images: images, size: size).padding(EdgeInsets(top: 2, leading: 31, bottom: 13, trailing: 14)) }
        }
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.ring))
    }
}

extension String {
    /// A title isn't Markdown, but people mark code in one all the same.
    var withoutTicks: String { replacingOccurrences(of: "`", with: "") }
}
