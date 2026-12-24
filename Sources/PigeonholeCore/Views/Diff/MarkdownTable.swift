import SwiftUI

struct MarkdownTable: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let rows: [[String]]
    let images: ImageLinks
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        TableLayout(columns: rows[0].count) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                    MarkdownRun(text: cell, images: images, size: size)
                        .font(type.ui(size - 0.5, index == 0 ? .semibold : .regular))
                        .foregroundStyle(index == 0 ? theme.dim : theme.text)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(index == 0 ? theme.slot : .clear)
                        .overlay(alignment: .top) { if index > 0 { theme.line.frame(height: 1) } }
                }
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(theme.ring))
    }
}

/// Columns as wide as their words, until there's no room and the long ones
/// wrap. A Grid would stretch a one-word column as wide as a sentence.
struct TableLayout: Layout {
    let columns: Int

    private func measure(_ width: CGFloat?, _ cells: Subviews) -> (widths: [CGFloat], heights: [CGFloat]) {
        guard columns > 0 else { return ([], []) }
        let ideal = (0..<columns).map { column in
            stride(from: column, to: cells.count, by: columns).map { cells[$0].sizeThatFits(.unspecified).width }.max() ?? 0
        }
        let widths = Self.fit(ideal, in: width ?? .infinity)
        let heights = stride(from: 0, to: cells.count, by: columns).map { start in
            (start..<min(start + columns, cells.count)).map { cells[$0].sizeThatFits(ProposedViewSize(width: widths[$0 - start], height: nil)).height }.max() ?? 0
        }
        return (widths, heights)
    }

    /// Short columns keep their width. The rest share what's left.
    static func fit(_ ideal: [CGFloat], in room: CGFloat) -> [CGFloat] {
        guard ideal.reduce(0, +) > room else { return ideal.map { $0.rounded(.up) } }
        var (left, open, widths) = (room, Set(ideal.indices), ideal)
        while !open.isEmpty {
            let share = left / CGFloat(open.count)
            let short = open.filter { ideal[$0] <= share }
            if short.isEmpty {
                for index in open { widths[index] = share.rounded(.down) }
                break
            }
            for index in short { left -= ideal[index] }
            open.subtract(short)
        }
        return widths
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (widths, heights) = measure(proposal.width, subviews)
        return CGSize(width: widths.reduce(0, +), height: heights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (widths, heights) = measure(bounds.width + 0.5, subviews)
        var y = bounds.minY
        for (row, height) in heights.enumerated() {
            var x = bounds.minX
            for column in 0..<columns where row * columns + column < subviews.count {
                subviews[row * columns + column].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: widths[column], height: height))
                x += widths[column]
            }
            y += height
        }
    }
}
