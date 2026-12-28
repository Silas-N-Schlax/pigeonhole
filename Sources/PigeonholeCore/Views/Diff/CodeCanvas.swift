import AppKit
import CoreText
import PigeonholeDiff
import SwiftUI

/// A PR comment beside the line it's on.
struct CommentPin: Equatable {
    let id: String
    let path: String
    let line: Int
    let isOnOldSide: Bool
    let author: Person
    let count: Int
}

/// Everything the code view draws.
struct CodeContent {
    var key = ""
    var version = 0
    var files: [FileDiff] = []
    var rows: [DiffRow] = []
    var styles: [String: FileStyles] = [:]
    var current: ChangeRef?
    var fresh: [String: Set<Int>] = [:]
    var freshAt = Date.distantPast
    var wraps = false
    var codeSize = AppConfig.Diff.codeSize
    var pins: [CommentPin] = []
    var avatars: [String: NSImage] = [:]
    /// What's being looked for, and the one match you're on.
    var find = ""
    var match: FindMatch?
    /// Which buttons float over a change, if any.
    var side: ChangeSide?
}

struct CodeActions {
    var select: (ChangeRef) -> Void = { _ in }
    var toggle: (ChangeRef) -> Void = { _ in }
    var discard: (ChangeRef) -> Void = { _ in }
    var openFold: (String) -> Void = { _ in }
    var openThread: (String) -> Void = { _ in }
    /// The file at the top, once you scroll to it yourself.
    var reached: (Int) -> Void = { _ in }
}

/// Draws the rows in view, and only those, so a huge file scrolls like a
/// small one. It stays the size of the window and draws at an offset, which
/// is what keeps the line numbers still while long lines slide under them.
final class CodeCanvas: NSView {
    private(set) var content = CodeContent()
    private(set) var style: CodeStyle
    var actions = CodeActions()
    /// The document's top left corner, as scrolled.
    var origin = CGPoint.zero { didSet { if origin != oldValue { needsDisplay = true; placeActions() } } }
    private(set) var documentSize = CGSize.zero

    private var tops: [CGFloat] = [0]
    private var lines: [CellKey: CodeLine] = [:]
    private var hovered: ChangeRef? { didSet { if hovered != oldValue { placeActions() } } }
    private var selection: Selection?
    /// A change you've pressed on but not let go of.
    private var pressed: ChangeRef?
    private var freshTimer: Timer?
    private lazy var buttons = NSHostingView(rootView: ChangeButtons(theme: style.theme))

    private struct CellKey: Hashable {
        let row: Int
        let isOld: Bool
    }

    private struct Spot: Comparable {
        var row: Int
        var index: Int

        static func < (one: Spot, other: Spot) -> Bool { (one.row, one.index) < (other.row, other.index) }
    }

    private struct Selection {
        /// Side by side, a drag stays in the column it began in.
        let isOld: Bool
        var anchor: Spot
        var head: Spot

        var range: ClosedRange<Spot> { min(anchor, head)...max(anchor, head) }
        var isEmpty: Bool { anchor == head }
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    init(style: CodeStyle) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        addSubview(buttons)
        buttons.isHidden = true
        setAccessibilityRole(.textArea)
        setAccessibilityLabel("Diff")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Made in code") }

    // MARK: - What's shown

    func show(_ new: CodeContent, style newStyle: CodeStyle) {
        let relaid = new.version != content.version || new.key != content.key || new.wraps != content.wraps || newStyle != style
        if new.key != content.key { hovered = nil }
        if relaid, new.rows != content.rows { selection = nil }
        content = new
        style = newStyle
        if relaid {
            lines = [:]
            layoutRows()
        }
        if Date().timeIntervalSince(new.freshAt) < AppConfig.Diff.freshSeconds { fadeFresh() }
        placeActions()
        needsDisplay = true
    }

    override func setFrameSize(_ size: NSSize) {
        let changed = size.width != frame.width
        super.setFrameSize(size)
        if changed {
            if content.wraps { lines = [:] }
            layoutRows()
        }
        placeActions()
        needsDisplay = true
    }

    private var isSplit: Bool { content.rows.contains { if case .pair = $0.content { true } else { false } } }

    private var hasSplit = false
    private var columnRoom: CGFloat { max(80, (hasSplit ? bounds.width / 2 : bounds.width) - AppConfig.Diff.gutterWidth) }
    private static let trailing: CGFloat = 90

    private func layoutRows() {
        hasSplit = isSplit
        tops = [0]
        tops.reserveCapacity(content.rows.count + 1)
        var widest: CGFloat = 0
        for (index, row) in content.rows.enumerated() {
            var height = style.lineHeight
            switch row.content {
            case .header: height = AppConfig.Diff.fileHeaderHeight
            case .fold, .gap: height = AppConfig.Diff.foldHeight
            case .note: height = AppConfig.Diff.fileHeaderHeight
            case .line(let cell):
                measure(cell, index, &height, &widest)
            case .pair(let old, let new):
                if let old { measure(old, index, &height, &widest, isOld: true) }
                if let new { measure(new, index, &height, &widest) }
            }
            tops.append(tops[index] + height)
        }
        // Room to bring the last line up off the bottom of the window.
        let slack = bounds.height * 0.4
        let overflow = content.wraps ? 0 : max(0, widest + Self.trailing - columnRoom)
        documentSize = CGSize(width: bounds.width + overflow, height: tops[tops.count - 1] + slack)
        (superview as? CodeDocument)?.canvasDidLayout()
    }

    /// Wrapped lines are laid out for real. Otherwise a count of columns is
    /// close enough to size the scroll bar, and far quicker.
    private func measure(_ cell: DiffCell, _ row: Int, _ height: inout CGFloat, _ widest: inout CGFloat, isOld: Bool? = nil) {
        var columns = 0
        for unit in cell.line.text.utf16.prefix(AppConfig.Diff.longestLine) { columns += unit == 9 ? 4 : unit > 0x1FFF ? 2 : 1 }
        let width = CGFloat(columns) * style.columnWidth
        // Emoji and the like can be wider than any guess, so near the limit
        // those lines get measured.
        let isPlain = cell.line.text.utf8.count == cell.line.text.utf16.count
        let most = isPlain ? width : width * 2
        if content.wraps {
            guard most > columnRoom - Self.trailing else { return }
            height = max(height, CGFloat(line(for: cell, row: row, isOld: isOld ?? cell.isOld).rows.count) * style.lineHeight)
        } else {
            guard most > columnRoom, most > widest, most != width else { return widest = max(widest, width) }
            widest = max(widest, self.line(for: cell, row: row, isOld: isOld ?? cell.isOld).width)
        }
    }

    private func line(for cell: DiffCell, row: Int, isOld: Bool) -> CodeLine {
        let key = CellKey(row: row, isOld: isOld)
        if let known = lines[key] { return known }
        if lines.count > 4_000 { lines = [:] }
        let path = content.files.indices.contains(content.rows[row].file) ? content.files[content.rows[row].file].path : ""
        let made = CodeLine(
            style.text(cell, runs: content.styles[path]?.runs(for: cell)),
            wrappingAt: content.wraps ? columnRoom - Self.trailing : nil, columnWidth: style.columnWidth
        )
        lines[key] = made
        return made
    }

    // MARK: - Finding rows

    private func row(at y: CGFloat) -> Int? {
        guard y >= 0, !content.rows.isEmpty, y < tops[tops.count - 1] else { return nil }
        var (low, high) = (0, content.rows.count - 1)
        while low < high {
            let middle = (low + high + 1) / 2
            if tops[middle] <= y { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// Where a change sits in the document.
    func span(of change: ChangeRef) -> ClosedRange<CGFloat>? {
        guard let first = content.rows.firstIndex(where: { $0.change == change }) else { return nil }
        var last = first
        while last + 1 < content.rows.count, content.rows[last + 1].change == change { last += 1 }
        return tops[first]...tops[last + 1]
    }

    /// Which row is at a height and how far into it, to find the same spot
    /// again once the rows have changed size.
    func spot(at y: CGFloat) -> (row: Int, part: CGFloat)? {
        row(at: y).map { ($0, (y - tops[$0]) / (tops[$0 + 1] - tops[$0])) }
    }

    func height(of spot: (row: Int, part: CGFloat)) -> CGFloat? {
        guard content.rows.indices.contains(spot.row) else { return nil }
        return tops[spot.row] + spot.part * (tops[spot.row + 1] - tops[spot.row])
    }

    /// Where a match sits in the document.
    func frame(of match: FindMatch) -> CGRect? {
        for (index, row) in content.rows.enumerated() where row.file == match.file {
            for entry in cells(row) {
                guard let cell = entry.cell, holds(match, cell, row: index, isOld: entry.isOld) else { continue }
                let line = line(for: cell, row: index, isOld: entry.isOld)
                return frames(of: match.range, in: line, x: entry.x + AppConfig.Diff.gutterWidth, y: tops[index]).first
            }
        }
        return nil
    }

    /// Where a search begins: what's highlighted, or the top line showing.
    var findSpot: FindSpot? {
        if let selection, !selection.isEmpty {
            let start = selection.range.lowerBound
            return findSpot(start.row, isOld: selection.isOld, index: start.index)
        }
        guard let first = row(at: max(0, origin.y)) else { return nil }
        return (first..<content.rows.count).lazy.compactMap { self.findSpot($0, isOld: false, index: 0) }.first
    }

    private func findSpot(_ row: Int, isOld: Bool, index: Int) -> FindSpot? {
        guard content.rows.indices.contains(row), let (cell, _, _, _) = entry(row, isOld: isOld),
              let line = cell.isOld ? cell.line.old : cell.line.new else { return nil }
        return FindSpot(file: content.rows[row].file, isOld: cell.isOld, line: line, index: index)
    }

    func file(at y: CGFloat) -> Int? { row(at: y).map { content.rows[$0].file } }

    func top(ofFile index: Int) -> CGFloat? { content.rows.firstIndex { $0.file == index }.map { tops[$0] } }

    private func cells(_ row: DiffRow) -> [(cell: DiffCell?, isOld: Bool, x: CGFloat, width: CGFloat)] {
        switch row.content {
        case .line(let cell): [(cell, cell.isOld, 0, bounds.width)]
        case .pair(let old, let new):
            [(old, true, 0, (bounds.width / 2).rounded()), (new, false, (bounds.width / 2).rounded(), bounds.width - (bounds.width / 2).rounded())]
        default: []
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        style.background.setFill()
        bounds.fill()
        guard let first = row(at: max(0, origin.y)) else { return }
        var index = first
        while index < content.rows.count, tops[index] - origin.y < bounds.height {
            draw(index, y: tops[index] - origin.y, height: tops[index + 1] - tops[index], context)
            index += 1
        }
        drawStickyHeader(from: first)
        drawMap()
    }

    private func draw(_ index: Int, y: CGFloat, height: CGFloat, _ context: CGContext) {
        let row = content.rows[index]
        switch row.content {
        case .header(let file): drawHeader(file, y: y)
        case .fold(_, let count): drawFold("Show \(plural(count, "unchanged line"))", y: y, isLink: true)
        case .gap(let count): drawFold("\(plural(count, "line")) not shown", y: y, isLink: false)
        case .note(let text):
            draw(text, at: CGPoint(x: 20, y: y + 18), font: style.labelFont, color: NSColor(style.theme.faint))
        case .line, .pair:
            let path = content.files[row.file].path
            for (cell, isOld, x, width) in cells(row) {
                let frame = CGRect(x: x, y: y, width: width, height: height)
                guard let cell else {
                    NSColor(style.theme.slot).withAlphaComponent(0.6).setFill()
                    frame.fill()
                    continue
                }
                draw(cell, index, isOld: isOld, in: frame, path: path, context)
            }
            if hasSplit, case .pair = row.content {
                NSColor(style.theme.line).setFill()
                CGRect(x: (bounds.width / 2).rounded() - 1, y: y, width: 1, height: height).fill()
            }
            if row.change != nil, row.change == content.current {
                NSColor(style.theme.accent).setFill()
                CGRect(x: 0, y: y, width: 3, height: height).fill()
            }
            drawPins(row, path: path, y: y)
        }
    }

    private func draw(_ cell: DiffCell, _ row: Int, isOld: Bool, in frame: CGRect, path: String, _ context: CGContext) {
        fill(for: cell, path: path).setFill()
        frame.fill()
        let line = line(for: cell, row: row, isOld: isOld)
        let left = frame.minX + AppConfig.Diff.gutterWidth
        let shift = left - origin.x

        context.saveGState()
        context.clip(to: CGRect(x: left - 2, y: frame.minY, width: frame.maxX - left + 2, height: frame.height))
        if let mark = cell.mark { drawMark(mark, line, x: shift, y: frame.minY, isOld: cell.isOld) }
        drawMatches(cell, line, row: row, isOld: isOld, x: shift, y: frame.minY)
        drawSelection(line, row: row, isOld: isOld, x: shift, y: frame.minY)
        let font = style.font
        let baseline = ((style.lineHeight + font.ascender + font.descender) / 2).rounded()
        for (offset, entry) in line.rows.enumerated() {
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: shift + entry.indent, y: frame.minY + CGFloat(offset) * style.lineHeight + baseline)
            CTLineDraw(entry.line, context)
        }
        context.restoreGState()

        let number = cell.isOld || (hasSplit && isOld) ? cell.line.old : cell.line.new
        // One column can't fit both numbers, so a removed line shows none.
        if let number, !(cell.isOld && !hasSplit) {
            let text = NSAttributedString(string: "\(number)", attributes: [.font: style.numberFont, .foregroundColor: NSColor(style.theme.faint)])
            let size = text.size()
            text.draw(at: CGPoint(x: left - 24 - size.width, y: frame.minY + (style.lineHeight - size.height) / 2))
        }
        if cell.kind != .context {
            let (sign, color) = cell.kind == .added ? ("+", style.theme.added) : ("−", style.theme.removed)
            let text = NSAttributedString(string: sign, attributes: [.font: style.labelFont, .foregroundColor: NSColor(color)])
            text.draw(at: CGPoint(x: left - 15, y: frame.minY + (style.lineHeight - text.size().height) / 2))
        }
        if cell.line.endsWithoutNewline, cell.kind != .context {
            let end = line.position(of: line.text.length)
            draw("no newline", at: CGPoint(x: shift + end.x + 14, y: frame.minY + CGFloat(end.row) * style.lineHeight + 4), font: style.numberFont, color: NSColor(style.theme.faint))
        }
    }

    private func fill(for cell: DiffCell, path: String) -> NSColor {
        switch cell.kind {
        case .context: return style.background
        case .removed: return style.removedFill
        case .added:
            guard let number = cell.line.new, content.fresh[path]?.contains(number) == true else { return style.addedFill }
            let age = Date().timeIntervalSince(content.freshAt) / AppConfig.Diff.freshSeconds
            guard age < 1 else { return style.addedFill }
            let glow = NSColor(style.theme.accentSoft).usingColorSpace(.sRGB) ?? style.addedFill
            return glow.blended(withFraction: max(0, (age - 0.3) / 0.7), of: style.addedFill) ?? style.addedFill
        }
    }

    /// One rounded shape per row, however many words changed, so two curved
    /// ends never meet in the middle of a line.
    private func drawMark(_ mark: Range<Int>, _ line: CodeLine, x: CGFloat, y: CGFloat, isOld: Bool) {
        (isOld ? style.removedMark : style.addedMark).setFill()
        for frame in frames(of: mark, in: line, x: x, y: y) {
            NSBezierPath(roundedRect: frame.insetBy(dx: 0, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
    }

    private func frames(of range: Range<Int>, in line: CodeLine, x: CGFloat, y: CGFloat) -> [CGRect] {
        line.rows.enumerated().compactMap { offset, entry in
            let end = offset + 1 < line.rows.count ? line.rows[offset + 1].start : line.text.length
            let (from, to) = (max(range.lowerBound, entry.start), min(range.upperBound, end))
            guard from < to else { return nil }
            let left = entry.indent + CTLineGetOffsetForStringIndex(entry.line, from, nil)
            let right = entry.indent + CTLineGetOffsetForStringIndex(entry.line, to, nil)
            return CGRect(x: x + left, y: y + CGFloat(offset) * style.lineHeight, width: right - left, height: style.lineHeight)
        }
    }

    private func drawMatches(_ cell: DiffCell, _ line: CodeLine, row: Int, isOld: Bool, x: CGFloat, y: CGFloat) {
        guard !content.find.isEmpty else { return }
        let current = content.match.flatMap { holds($0, cell, row: row, isOld: isOld) ? $0.range : nil }
        for range in DiffFind.ranges(of: content.find, in: cell.line.text) {
            for frame in frames(of: range, in: line, x: x, y: y) {
                let shape = NSBezierPath(roundedRect: frame.insetBy(dx: -1, dy: 2), xRadius: 3, yRadius: 3)
                (range == current ? style.matchFill : style.otherMatchFill).setFill()
                shape.fill()
                guard range == current else { continue }
                NSColor(style.theme.text).setStroke()
                shape.lineWidth = 1.5
                shape.stroke()
            }
        }
    }

    /// Side by side, an unchanged line shows twice but counts as the new one.
    private func holds(_ match: FindMatch, _ cell: DiffCell, row: Int, isOld: Bool) -> Bool {
        content.rows[row].file == match.file && cell.isOld == match.isOld && (cell.isOld || !(hasSplit && isOld))
            && (match.isOld ? cell.line.old : cell.line.new) == match.line
    }

    private func drawSelection(_ line: CodeLine, row: Int, isOld: Bool, x: CGFloat, y: CGFloat) {
        guard let range = selectedRange(in: row, isOld: isOld, length: line.text.length) else { return }
        NSColor(style.theme.accent).withAlphaComponent(0.32).setFill()
        frames(of: range, in: line, x: x, y: y).forEach { $0.fill() }
        // Shows that the line's end came along too.
        if let selection, row < selection.range.upperBound.row, range.isEmpty { CGRect(x: x, y: y, width: 5, height: style.lineHeight).fill() }
    }

    private func drawFold(_ text: String, y: CGFloat, isLink: Bool) {
        NSColor(style.theme.slot).setFill()
        CGRect(x: 0, y: y, width: bounds.width, height: AppConfig.Diff.foldHeight).fill()
        draw(text, at: CGPoint(x: AppConfig.Diff.gutterWidth, y: y + 7), font: style.labelFont, color: NSColor(isLink ? style.theme.dim : style.theme.faint))
    }

    private func drawHeader(_ index: Int, y: CGFloat) {
        guard content.files.indices.contains(index) else { return }
        let file = content.files[index]
        style.background.setFill()
        CGRect(x: 0, y: y, width: bounds.width, height: AppConfig.Diff.fileHeaderHeight).fill()
        NSColor(style.theme.line).setFill()
        CGRect(x: 0, y: y + AppConfig.Diff.fileHeaderHeight - 7, width: bounds.width, height: 1).fill()
        var x: CGFloat = 20
        let top = y + 20
        func add(_ text: String, _ font: NSFont, _ color: Color, gap: CGFloat = 8) {
            guard !text.isEmpty else { return }
            x += draw(text, at: CGPoint(x: x, y: top + (font == style.labelBold ? 0 : 1)), font: font, color: NSColor(color)) + gap
        }
        add(FilePath.name(file.path), style.labelBold, style.theme.text)
        add(FilePath.folder(file.path), style.labelFont, style.theme.faint, gap: 14)
        if file.additions > 0 { add("+\(file.additions)", style.labelFont, style.theme.added, gap: 5) }
        if file.deletions > 0 { add("−\(file.deletions)", style.labelFont, style.theme.removed) }
    }

    /// The file you're in keeps its name at the top until the next arrives.
    private func drawStickyHeader(from first: Int) {
        guard case .header? = content.rows.first?.content else { return }
        let file = content.rows[first].file
        guard let top = top(ofFile: file), top < origin.y else { return }
        let next = self.top(ofFile: file + 1).map { $0 - origin.y - AppConfig.Diff.fileHeaderHeight } ?? 0
        drawHeader(file, y: min(-10, next))
    }

    @discardableResult
    private func draw(_ text: String, at point: CGPoint, font: NSFont, color: NSColor) -> CGFloat {
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        string.draw(at: point)
        return string.size().width
    }

    // MARK: - Marks down the edge

    /// Where every change is in the whole file, down the right edge.
    private func marks() -> [(frame: CGRect, change: ChangeRef, isRemoval: Bool)] {
        let total = max(tops[tops.count - 1], bounds.height)
        guard !content.rows.isEmpty, documentSize.height > bounds.height, !content.rows.allSatisfy({ $0.change != nil }) else { return [] }
        var found: [(frame: CGRect, change: ChangeRef, isRemoval: Bool)] = []
        for (index, row) in content.rows.enumerated() {
            guard let change = row.change else { continue }
            let removal: Bool = switch row.content {
            case .line(let cell): cell.isOld
            case .pair(_, let new): new == nil
            default: false
            }
            let (top, bottom) = (tops[index] / total * bounds.height, tops[index + 1] / total * bounds.height)
            if let last = found.last, last.change == change {
                found[found.count - 1] = (CGRect(x: last.frame.minX, y: last.frame.minY, width: 6, height: max(4, bottom - last.frame.minY)), change, last.isRemoval && removal)
            } else {
                found.append((CGRect(x: bounds.width - 9, y: top, width: 6, height: max(4, bottom - top)), change, removal))
            }
        }
        return found
    }

    private func drawMap() {
        for mark in marks() {
            NSColor(mark.isRemoval ? style.theme.tag(0).dot : style.theme.good).withAlphaComponent(0.75).setFill()
            NSBezierPath(roundedRect: mark.frame, xRadius: 3, yRadius: 3).fill()
        }
    }

    // MARK: - Comment pins

    private func pins(_ row: DiffRow, path: String, y: CGFloat) -> [(CommentPin, CGRect)] {
        guard !content.pins.isEmpty else { return [] }
        var (right, middle) = (bounds.width - 24, bounds.width / 2 - 12)
        return content.pins.filter { pin in
            pin.path == path && cells(row).contains { entry in
                guard let cell = entry.cell else { return false }
                return pin.isOnOldSide ? cell.isOld && cell.line.old == pin.line : !cell.isOld && !(hasSplit && entry.isOld) && cell.line.new == pin.line
            }
        }.map { pin in
            let width: CGFloat = pin.count > 1 ? 42 : 24
            // Side by side, a removed line is in the left half.
            let isLeft = hasSplit && pin.isOnOldSide
            defer { if isLeft { middle -= width + 4 } else { right -= width + 4 } }
            return (pin, CGRect(x: (isLeft ? middle : right) - width, y: y + (style.lineHeight - 20) / 2, width: width, height: 20))
        }
    }

    private func drawPins(_ row: DiffRow, path: String, y: CGFloat) {
        for (pin, frame) in pins(row, path: path, y: y) {
            let shape = NSBezierPath(roundedRect: frame, xRadius: 10, yRadius: 10)
            NSColor(style.theme.control).setFill()
            shape.fill()
            NSColor(style.theme.ringStrong).setStroke()
            shape.stroke()
            let face = CGRect(x: frame.minX + 3, y: frame.minY + 2, width: 16, height: 16)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(ovalIn: face).addClip()
            if let image = content.avatars[pin.author.login] {
                image.draw(in: face, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                NSColor(style.theme.accentSoft).setFill()
                face.fill()
                let letter = String(pin.author.login.prefix(1)).uppercased()
                draw(letter, at: CGPoint(x: face.minX + 4.5, y: face.minY + 1.5), font: .systemFont(ofSize: 10, weight: .semibold), color: NSColor(style.theme.accentSoftText))
            }
            NSGraphicsContext.restoreGraphicsState()
            if pin.count > 1 {
                draw("\(pin.count)", at: CGPoint(x: face.maxX + 6, y: frame.minY + 3), font: .systemFont(ofSize: 11, weight: .medium), color: NSColor(style.theme.dim))
            }
        }
    }

    // MARK: - Buttons on a change

    private func placeActions() {
        guard let side = content.side, let change = hovered ?? content.current, let span = span(of: change) else {
            buttons.isHidden = true
            return
        }
        let (top, bottom) = (span.lowerBound - origin.y, span.upperBound - origin.y)
        guard bottom > 0, top < bounds.height else {
            buttons.isHidden = true
            return
        }
        buttons.rootView = ChangeButtons(
            theme: style.theme, isStaged: side == .staged,
            toggle: { [weak self] in self?.actions.toggle(change) },
            discard: { [weak self] in self?.actions.discard(change) }
        )
        let size = buttons.fittingSize
        buttons.isHidden = false
        // Follows a long change down while any of it is in view.
        let y = min(max(top - 1, 4), bottom - size.height + 1)
        buttons.frame = CGRect(x: bounds.width - size.width - 26, y: max(y, top - 1), width: size.width, height: size.height)
    }

    // MARK: - Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point.y + origin.y).map { content.rows[$0] }
        if !buttons.frame.contains(point) { hovered = row?.change }
        switch row?.content {
        case .fold: NSCursor.pointingHand.set()
        case .line, .pair: (point.x > bounds.width - 12 ? NSCursor.arrow : .iBeam).set()
        default: NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) { hovered = nil }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressed = nil
        let point = convert(event.locationInWindow, from: nil)
        if point.x > bounds.width - 14, let mark = marks().first(where: { $0.frame.insetBy(dx: -6, dy: -3).contains(point) }) {
            actions.select(mark.change)
            return
        }
        guard let index = row(at: point.y + origin.y) else {
            selection = nil
            needsDisplay = true
            return
        }
        let row = content.rows[index]
        if case .fold(let key, _) = row.content { return actions.openFold(key) }
        if content.files.indices.contains(row.file),
           let pin = pins(row, path: content.files[row.file].path, y: tops[index] - origin.y).first(where: { $0.1.contains(point) }) {
            return actions.openThread(pin.0.id)
        }
        // Picking it can scroll, which would drag the code out from under you.
        pressed = row.change == content.current ? nil : row.change
        let isOld = hasSplit && point.x < bounds.width / 2
        let spot = spot(at: point, isOld: isOld)
        if event.modifierFlags.contains(.shift), selection != nil {
            selection?.head = spot
        } else {
            selection = Selection(isOld: isOld, anchor: spot, head: spot)
            if event.clickCount == 2 { selectWord() }
            if event.clickCount > 2 { selection?.anchor.index = 0; selection?.head.index = .max }
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let selection else { return }
        autoscroll(with: event)
        self.selection?.head = spot(at: convert(event.locationInWindow, from: nil), isOld: selection.isOld)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if let pressed, selection?.isEmpty != false { actions.select(pressed) }
        pressed = nil
    }

    private func spot(at point: CGPoint, isOld: Bool) -> Spot {
        let y = max(0, min(point.y + origin.y, tops[tops.count - 1] - 1))
        guard let index = row(at: y), let (cell, side, x, _) = entry(index, isOld: isOld) else { return Spot(row: row(at: y) ?? 0, index: 0) }
        let line = line(for: cell, row: index, isOld: side)
        let offset = Int((y - tops[index]) / style.lineHeight)
        return Spot(row: index, index: line.index(at: point.x - x - AppConfig.Diff.gutterWidth + origin.x, row: offset))
    }

    private func entry(_ row: Int, isOld: Bool) -> (DiffCell, Bool, CGFloat, CGFloat)? {
        let found = cells(content.rows[row])
        guard let entry = found.count == 1 ? found.first : found.first(where: { $0.isOld == isOld }), let cell = entry.cell else { return nil }
        return (cell, entry.isOld, entry.x, entry.width)
    }

    private func selectWord() {
        guard let spot = selection?.head, let selection, let (cell, side, _, _) = entry(spot.row, isOld: selection.isOld) else { return }
        let text = line(for: cell, row: spot.row, isOld: side).text
        guard text.length > 0 else { return }
        let word = text.doubleClick(at: min(spot.index, text.length - 1))
        self.selection?.anchor.index = word.location
        self.selection?.head.index = word.upperBound
    }

    // MARK: - Copying

    private func selectedRange(in row: Int, isOld: Bool, length: Int) -> Range<Int>? {
        guard let selection, !selection.isEmpty, !hasSplit || selection.isOld == isOld else { return nil }
        let range = selection.range
        guard row >= range.lowerBound.row, row <= range.upperBound.row else { return nil }
        let from = row == range.lowerBound.row ? min(range.lowerBound.index, length) : 0
        let to = row == range.upperBound.row ? min(range.upperBound.index, length) : length
        return from..<max(from, to)
    }

    var selectedText: String? {
        guard let selection, !selection.isEmpty else { return nil }
        let lines = (selection.range.lowerBound.row...selection.range.upperBound.row).compactMap { index -> String? in
            guard content.rows.indices.contains(index), let (cell, side, _, _) = entry(index, isOld: selection.isOld) else { return nil }
            // From the file itself, not a line cut short to draw.
            let text = cell.line.text as NSString
            return selectedRange(in: index, isOld: side, length: text.length).map { text.substring(with: NSRange($0)) }
        }
        return lines.joined(separator: "\n")
    }

    @objc func copy(_ sender: Any?) {
        guard let selectedText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selectedText, forType: .string)
    }

    override func selectAll(_ sender: Any?) {
        guard !content.rows.isEmpty else { return }
        selection = Selection(isOld: selection?.isOld ?? false, anchor: Spot(row: 0, index: 0), head: Spot(row: content.rows.count - 1, index: .max))
        needsDisplay = true
    }

    override func accessibilityValue() -> Any? {
        content.rows.compactMap { row -> String? in
            switch row.content {
            case .line(let cell): (cell.kind == .added ? "+ " : cell.isOld ? "- " : "  ") + cell.line.text
            case .pair(let old, let new): new.map { ($0.kind == .added ? "+ " : "  ") + $0.line.text } ?? old.map { "- " + $0.line.text }
            case .header(let file): content.files[file].path
            default: nil
            }
        }.joined(separator: "\n")
    }

    // MARK: - Lines that just arrived

    private func fadeFresh() {
        guard freshTimer == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        freshTimer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, Date().timeIntervalSince(self.content.freshAt) < AppConfig.Diff.freshSeconds else {
                    timer.invalidate()
                    self?.freshTimer = nil
                    self?.needsDisplay = true
                    return
                }
                self.needsDisplay = true
            }
        }
    }
}

private struct ChangeButtons: View {
    let theme: Theme
    var isStaged = false
    var toggle: () -> Void = {}
    var discard: () -> Void = {}

    var body: some View {
        HStack(spacing: 2) {
            if !isStaged { ChangeButton(theme: theme, title: "Undo", action: discard) }
            ChangeButton(theme: theme, title: isStaged ? "Unstage" : "Stage", action: toggle)
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.control))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.ringStrong))
        .fixedSize()
    }
}

private struct ChangeButton: View {
    let theme: Theme
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovering ? theme.text : theme.dim)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? theme.segOn : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
