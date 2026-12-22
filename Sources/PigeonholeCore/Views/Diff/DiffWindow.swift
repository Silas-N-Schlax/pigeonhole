import AppKit
import SwiftUI

/// A diff window. The header is ours, so the close, minimise and zoom
/// buttons have to be moved down to its middle.
public final class DiffWindow: NSWindow {
    public private(set) var session: DiffSession
    /// Where F puts it back to.
    public var smallFrame = NSRect.zero
    private let state: AppState

    public init(session: DiffSession, state: AppState) {
        self.session = session
        self.state = state
        super.init(
            contentRect: NSRect(origin: .zero, size: AppConfig.Diff.windowSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false
        )
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isReleasedWhenClosed = false
        minSize = AppConfig.Diff.windowMinimum
        show(session)
        apply(state.theme)
    }

    /// Fills the window with another branch. A new view each time, so
    /// nothing from the last one is left scrolled or half open.
    public func show(_ session: DiffSession) {
        self.session = session
        title = "\(session.target.branch), \(session.target.repoLabel)"
        contentView = NSHostingView(rootView: ThemedRoot { DiffWindowView(session: session) }.environment(state))
        // Otherwise the commit box takes the cursor, and with it the arrows.
        initialFirstResponder = contentView
        makeFirstResponder(contentView)
        placeButtons()
    }

    public func apply(_ theme: Theme) {
        appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        backgroundColor = theme.windowColor
    }

    override public func layoutIfNeeded() {
        super.layoutIfNeeded()
        placeButtons()
    }

    public func placeButtons() {
        guard !styleMask.contains(.fullScreen) else { return }
        let height = AppConfig.Diff.headerHeight
        let kinds: [ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        guard let bar = standardWindowButton(.closeButton)?.superview, let holder = bar.superview else { return }
        let frame = NSRect(x: 0, y: self.frame.height - height, width: self.frame.width, height: height)
        if holder.frame != frame { holder.frame = frame }
        for (index, kind) in kinds.enumerated() {
            guard let button = standardWindowButton(kind) else { continue }
            let origin = NSPoint(x: 16 + CGFloat(index) * 20, y: ((height - button.frame.height) / 2).rounded())
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }
}
