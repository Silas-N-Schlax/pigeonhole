import AppKit
import PigeonholeDiff
import SwiftUI

/// The scrolling part: as big as the whole diff, but holding only a canvas
/// that follows what's in view.
final class CodeDocument: NSView {
    let canvas: CodeCanvas

    init(canvas: CodeCanvas) {
        self.canvas = canvas
        super.init(frame: .zero)
        addSubview(canvas)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Made in code") }

    override var isFlipped: Bool { true }
    /// Drawing ahead of the scroll would show the canvas where it was.
    override class var isCompatibleWithResponsiveScrolling: Bool { false }

    func canvasDidLayout() {
        if frame.size != canvas.documentSize { setFrameSize(canvas.documentSize) }
    }
}

final class CodeScrollView: NSScrollView {
    let canvas: CodeCanvas
    private var shownKey = ""
    private var shownReveal: Int?
    /// Where you'd scrolled each thing to, so going back lands you there.
    private var places: [String: CGPoint] = [:]

    init(style: CodeStyle) {
        canvas = CodeCanvas(style: style)
        super.init(frame: .zero)
        documentView = CodeDocument(canvas: canvas)
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        drawsBackground = false
        horizontalScrollElasticity = .none
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(follow), name: NSView.boundsDidChangeNotification, object: contentView)
        // Only your own scrolling. A jump already knows where it's going.
        NotificationCenter.default.addObserver(self, selector: #selector(didScroll), name: NSScrollView.didLiveScrollNotification, object: self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Made in code") }

    override func tile() {
        super.tile()
        follow()
    }

    @objc private func didScroll() {
        if let file = canvas.file(at: max(0, contentView.bounds.minY + 1)) { canvas.actions.reached(file) }
    }

    @objc private func follow() {
        let visible = contentView.bounds
        if canvas.frame.size != visible.size { canvas.setFrameSize(visible.size) }
        canvas.setFrameOrigin(visible.origin)
        canvas.origin = visible.origin
    }

    func show(_ content: CodeContent, style: CodeStyle, reveal: DiffPaneModel.Reveal?) {
        let isNew = content.key != shownKey
        if isNew, !shownKey.isEmpty { places[shownKey] = contentView.bounds.origin }
        let isResized = !isNew && style.lineHeight != canvas.style.lineHeight
        let spot = isResized ? canvas.spot(at: contentView.bounds.minY) : nil
        canvas.show(content, style: style)
        // The line you were reading stays at the top.
        if let spot, let height = canvas.height(of: spot) { move(to: CGPoint(x: contentView.bounds.minX, y: height), animated: false) }
        if isNew {
            shownKey = content.key
            move(to: places[content.key] ?? .zero, animated: false)
        }
        guard let reveal, reveal.id != shownReveal, !content.rows.isEmpty else { return }
        shownReveal = reveal.id
        bring(reveal.place, animated: !isNew)
    }

    private func bring(_ place: DiffPaneModel.Reveal.Place, animated: Bool) {
        layoutSubtreeIfNeeded()
        let visible = contentView.bounds
        switch place {
        // Where you left off, which `show` has already gone to.
        case .top: break
        case .file(let index):
            if let top = canvas.top(ofFile: index) { move(to: CGPoint(x: 0, y: top), animated: animated) }
        case .match(let match):
            guard let frame = canvas.frame(of: match) else { return }
            let isShown = frame.minY >= visible.minY + 60 && frame.maxY <= visible.maxY - 60
            let y = isShown ? visible.minY : frame.minY - visible.height / 3
            // Back to the line's start when the match shows from there.
            let isNear = frame.maxX <= visible.width - 40
            let isAcross = frame.minX >= visible.minX + AppConfig.Diff.gutterWidth && frame.maxX <= visible.maxX - 40
            let x = isAcross ? visible.minX : isNear ? 0 : frame.minX - visible.width / 2
            if !isShown || !isAcross { move(to: CGPoint(x: x, y: y), animated: animated) }
        case .change(let change):
            guard let span = canvas.span(of: change) else { return }
            let margin: CGFloat = 60
            let isShown = span.lowerBound >= visible.minY + margin && min(span.upperBound, span.lowerBound + visible.height / 2) <= visible.maxY - margin
            guard !isShown else { return }
            // A third of the way down leaves room to see what's around it.
            move(to: CGPoint(x: visible.minX, y: span.lowerBound - visible.height / 3), animated: animated)
        }
    }

    private func move(to point: CGPoint, animated: Bool) {
        let limit = max(0, canvas.documentSize.height - contentView.bounds.height)
        let side = max(0, canvas.documentSize.width - contentView.bounds.width)
        let target = CGPoint(x: min(max(0, point.x), side), y: min(max(0, point.y), limit))
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = AppConfig.Motion.quick
                contentView.animator().setBoundsOrigin(target)
            }
        } else {
            contentView.scroll(to: target)
        }
        reflectScrolledClipView(contentView)
    }
}

struct CodeView: NSViewRepresentable {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let content: CodeContent
    var reveal: DiffPaneModel.Reveal?
    var actions = CodeActions()
    var reader: CodeReader?

    func makeNSView(context: Context) -> CodeScrollView {
        let view = CodeScrollView(style: CodeStyle(theme: theme, typography: type, codeSize: content.codeSize))
        reader?.canvas = view.canvas
        return view
    }

    func updateNSView(_ view: CodeScrollView, context: Context) {
        view.canvas.actions = actions
        view.show(content, style: CodeStyle(theme: theme, typography: type, codeSize: content.codeSize), reveal: reveal)
    }
}
