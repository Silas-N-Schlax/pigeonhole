import AppKit
import PigeonholeCore
import PigeonholeDiff

/// Every open diff window. While there's one, Pigeonhole is an ordinary app
/// in the Dock and ⌘Tab; otherwise it lives in the menu bar alone.
@MainActor
final class DiffWindows: NSObject, NSWindowDelegate {
    private let state: AppState
    private var windows: [String: DiffWindow] = [:]
    /// Where F puts a window back to.
    private var smallFrames: [String: NSRect] = [:]
    private var lastTarget: DiffTarget?
    private var monitor: Any?

    init(_ state: AppState) {
        self.state = state
        super.init()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { (event.window as? DiffWindow)?.session.handle(event) ?? false }
            return handled ? nil : event
        }
    }

    func open(_ target: DiffTarget) {
        lastTarget = target
        let window = windows[target.id] ?? make(target)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        window.placeButtons()
    }

    private func make(_ target: DiffTarget) -> DiffWindow {
        let session = state.diffSession(for: target)
        let window = DiffWindow(session: session, state: state)
        window.delegate = self
        session.onToggleFullScreen = { [weak self, weak window] in
            if let window { self?.toggleFill(window) }
        }
        windows[target.id] = window
        let screen = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        smallFrames[target.id] = Self.smallFrame(on: screen, offset: windows.count - 1)
        window.setFrame(screen, display: false)
        session.start(refreshEvery: state.refreshMinutes)
        return window
    }

    private static func smallFrame(on screen: NSRect, offset: Int) -> NSRect {
        let size = AppConfig.Diff.windowSize
        let (width, height) = (min(size.width, screen.width * 0.8), min(size.height, screen.height * 0.8))
        let shift = CGFloat(offset % 6) * 24
        return NSRect(x: screen.midX - width / 2 + shift, y: screen.midY - height / 2 - shift, width: width, height: height)
    }

    /// Fills the screen, or goes back to how it was. Not macOS full screen,
    /// which would put it in a space of its own.
    private func toggleFill(_ window: DiffWindow) {
        // Unless you put it in one yourself, when F brings it back.
        if window.styleMask.contains(.fullScreen) { return window.toggleFullScreen(nil) }
        guard let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let id = window.session.id
        if window.frame == screen {
            window.setFrame(smallFrames[id] ?? Self.smallFrame(on: screen, offset: 0), display: true, animate: true)
        } else {
            smallFrames[id] = window.frame
            window.setFrame(screen, display: true, animate: true)
        }
    }

    /// The shortcut: away if they're in front, otherwise here. With none
    /// open it brings back the last one, or the first with work in it.
    func toggle() {
        if windows.isEmpty {
            if let target = lastTarget ?? state.firstDiffTarget { open(target) }
        } else if NSApp.isActive, NSApp.keyWindow is DiffWindow {
            NSApp.hide(nil)
        } else {
            bringForward()
        }
    }

    func bringForward() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        // Front to back, so the one you had on top ends up on top again.
        let ordered = NSApp.orderedWindows.compactMap { $0 as? DiffWindow }
        for window in ordered.reversed() { window.orderFront(nil) }
        (ordered.first ?? windows.values.first)?.makeKeyAndOrderFront(nil)
    }

    var isEmpty: Bool { windows.isEmpty }

    func apply(_ theme: Theme) { windows.values.forEach { $0.apply(theme) } }

    // MARK: - Window events

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? DiffWindow else { return }
        window.session.stop()
        windows[window.session.id] = nil
        smallFrames[window.session.id] = nil
        if windows.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    func windowDidResize(_ notification: Notification) { (notification.object as? DiffWindow)?.placeButtons() }
    func windowDidBecomeKey(_ notification: Notification) { (notification.object as? DiffWindow)?.placeButtons() }
    func windowDidExitFullScreen(_ notification: Notification) { (notification.object as? DiffWindow)?.placeButtons() }
}
