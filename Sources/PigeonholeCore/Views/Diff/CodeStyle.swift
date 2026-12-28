import AppKit
import CoreText
import PigeonholeDiff
import SwiftUI

/// The fonts, sizes and colors code is drawn with.
public struct CodeStyle: Equatable {
    let theme: Theme
    let font: NSFont
    let numberFont: NSFont
    let labelFont: NSFont
    let labelBold: NSFont
    let lineHeight: CGFloat
    let columnWidth: CGFloat

    /// The font VS Code uses, or else the one picked for the app.
    @MainActor
    init(theme: Theme, typography: Typography, families: [String]? = nil, codeSize: CGFloat = AppConfig.Diff.codeSize) {
        let families = families ?? Self.editorFamilies
        self.theme = theme
        let scale = typography.size.scale
        let size = codeSize * scale
        let picked: String? = if case .named(let family) = typography.preset.mono { family } else { nil }
        let manager = NSFontManager.shared
        font = (families + [picked].compactMap { $0 }).lazy
            .compactMap { manager.font(withFamily: $0, traits: [], weight: 5, size: size) }.first
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        numberFont = .monospacedDigitSystemFont(ofSize: 11 * scale, weight: .regular)
        labelFont = .systemFont(ofSize: 12 * scale)
        labelBold = .systemFont(ofSize: 13 * scale, weight: .semibold)
        lineHeight = (AppConfig.Diff.codeLineHeight * scale * codeSize / AppConfig.Diff.codeSize).rounded()
        columnWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
    }

    @MainActor public static var editorFamilies: [String] = []

    var background: NSColor { NSColor(theme.window) }
    var addedFill: NSColor { blend(theme.good, 0.13) }
    var removedFill: NSColor { blend(theme.tag(0).dot, 0.13) }
    var addedMark: NSColor { blend(theme.good, theme.isDark ? 0.45 : 0.32) }
    var removedMark: NSColor { blend(theme.tag(0).dot, theme.isDark ? 0.42 : 0.26) }

    var matchFill: NSColor { blend(theme.tag(2).dot, theme.isDark ? 0.55 : 0.6) }
    var otherMatchFill: NSColor { blend(theme.tag(2).dot, theme.isDark ? 0.3 : 0.35) }

    private func blend(_ color: Color, _ amount: CGFloat) -> NSColor {
        let base = theme.windowColor
        return base.blended(withFraction: amount, of: NSColor(color).usingColorSpace(.sRGB) ?? base) ?? base
    }

    func text(_ cell: DiffCell, runs: [StyleRun]?) -> NSAttributedString {
        let line = cell.line.text
        let isCut = line.utf16.count > AppConfig.Diff.longestLine
        let shown = isCut ? String(line.prefix(AppConfig.Diff.longestLine)) + " …" : line
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = []
        paragraph.defaultTabInterval = columnWidth * 4
        let text = NSMutableAttributedString(string: shown, attributes: [
            .font: font, .foregroundColor: NSColor(theme.text), .paragraphStyle: paragraph,
        ])
        guard let runs, !isCut, runs.reduce(0, { $0 + $1.length }) == text.length else { return text }
        var start = 0
        for run in runs {
            let range = NSRange(location: start, length: run.length)
            start += run.length
            text.addAttribute(.foregroundColor, value: readable(run.style.color), range: range)
            if run.style.isItalic || run.style.isBold {
                var traits: NSFontTraitMask = []
                if run.style.isItalic { traits.insert(.italicFontMask) }
                if run.style.isBold { traits.insert(.boldFontMask) }
                let styled = NSFontManager.shared.convert(font, toHaveTrait: traits)
                text.addAttribute(.font, value: styled, range: range)
                // Fira Code has no italic, so lean it the way VS Code does.
                // Minus, because the canvas draws text upside down.
                if run.style.isItalic, !NSFontManager.shared.traits(of: styled).contains(.italicFontMask) {
                    var lean = CGAffineTransform(a: 1, b: 0, c: -0.2, d: 1, tx: 0, ty: 0)
                    text.addAttribute(.font, value: CTFontCreateCopyWithAttributes(styled, styled.pointSize, &lean, nil), range: range)
                }
            }
        }
        return text
    }

    /// The theme was drawn for its own background. On ours a few of its
    /// colors come out too faint to read, so those move toward the text.
    private func readable(_ hex: UInt32) -> NSColor {
        let color = NSColor(hex: hex)
        for step in 0..<6 {
            let mixed = color.blended(withFraction: CGFloat(step) * 0.15, of: NSColor(theme.text)) ?? color
            if Self.contrast(mixed, theme.windowColor) >= 3.6 { return mixed }
        }
        return NSColor(theme.text)
    }

    static func contrast(_ one: NSColor, _ other: NSColor) -> CGFloat {
        func luminance(_ color: NSColor) -> CGFloat {
            guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
            func linear(_ value: CGFloat) -> CGFloat { value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        }
        let (a, b) = (luminance(one) + 0.05, luminance(other) + 0.05)
        return max(a, b) / min(a, b)
    }
}

/// One line of code, split into as many rows as it wraps to.
final class CodeLine {
    let text: NSAttributedString
    let rows: [(line: CTLine, start: Int, indent: CGFloat)]
    let width: CGFloat

    init(_ text: NSAttributedString, wrappingAt limit: CGFloat?, columnWidth: CGFloat) {
        self.text = text
        let setter = CTTypesetterCreateWithAttributedString(text)
        guard let limit, text.length > 0 else {
            let line = CTTypesetterCreateLine(setter, CFRange(location: 0, length: text.length))
            rows = [(line, 0, 0)]
            width = CTLineGetTypographicBounds(line, nil, nil, nil)
            return
        }
        // Wrapped rows hang two past the line's own indent.
        let lead = text.string.prefix { $0 == " " }.count + 2
        let hang = min(CGFloat(lead) * columnWidth, limit / 2)
        var rows: [(line: CTLine, start: Int, indent: CGFloat)] = []
        var start = 0
        while start < text.length {
            let indent = rows.isEmpty ? 0 : hang
            let room = Double(max(limit - indent, columnWidth * 4))
            var count = CTTypesetterSuggestLineBreak(setter, start, room)
            if count == 0 { count = max(1, CTTypesetterSuggestClusterBreak(setter, start, room)) }
            rows.append((CTTypesetterCreateLine(setter, CFRange(location: start, length: count)), start, indent))
            start += count
        }
        self.rows = rows
        width = limit
    }

    /// Where a character sits: which row, and how far along.
    func position(of index: Int) -> (row: Int, x: CGFloat) {
        let row = rows.lastIndex { $0.start <= index } ?? 0
        return (row, rows[row].indent + CTLineGetOffsetForStringIndex(rows[row].line, index, nil))
    }

    func index(at x: CGFloat, row: Int) -> Int {
        let entry = rows[max(0, min(rows.count - 1, row))]
        let found = CTLineGetStringIndexForPosition(entry.line, CGPoint(x: x - entry.indent, y: 0))
        return found == kCFNotFound ? entry.start : found
    }
}
