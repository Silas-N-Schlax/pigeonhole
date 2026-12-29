import AppKit
import PigeonholeCore
import PigeonholeDiff

/// Every open diff window. While there's one, Pigeonhole is an ordinary app
/// in the Dock and ⌘Tab; otherwise it lives in the menu bar alone.
@MainActor
final class DiffWindows: NSObject, NSWindowDelegate {
    private let state: AppState
    private var windows: [DiffWindow] = []
    private var lastTarget: DiffTarget?
    private var monitor: Any?

    init(_ state: AppState, isBoardShowing: @escaping @MainActor () -> Bool) {
        self.state = state
        super.init()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated {
                guard let window = event.window as? DiffWindow, !isBoardShowing() else { return false }
                return window.session.handle(event)
            }
            return handled ? nil : event
        }
    }

    /// In a window of its own. A folder that already has one gets that one,
    /// since two on the same files would only get in each other's way.
    func open(_ target: DiffTarget) {
        lastTarget = target
        let window = window(on: target) ?? make(target)
        if NSApp.activationPolicy() == .regular || !NSApp.isActive { return present(window) }
        stepBack { [weak self, weak window] in
            // Closed in the moment since.
            guard let self, let window, windows.contains(window) else { return }
            present(window)
        }
    }

    /// macOS puts an app at the front of ⌘Tab as it comes forward. Opened
    /// from the board we already are, so joining the list then would leave
    /// us last in it for good. This lets us come forward again as part of it.
    private func stepBack(then arrive: @escaping @MainActor () -> Void) {
        var hasArrived = false
        var observer: NSObjectProtocol?
        func finish(after delay: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if let observer { NotificationCenter.default.removeObserver(observer) }
                guard !hasArrived else { return }
                hasArrived = true
                MainActor.assumeIsolated(arrive)
            }
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { finish(after: AppConfig.Dock.arrivalDelay) }
        }
        finish(after: AppConfig.Dock.arrivalPatience)
        NSApp.hide(nil)
    }

    private func present(_ window: DiffWindow) {
        NSApp.setActivationPolicy(.regular)
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        window.placeButtons()
    }

    private func make(_ target: DiffTarget) -> DiffWindow {
        let window = DiffWindow(session: state.diffSession(for: target), state: state)
        window.delegate = self
        windows.append(window)
        let screen = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        window.smallFrame = Self.smallFrame(on: screen, offset: windows.count - 1)
        window.setFrame(screen, display: false)
        begin(window)
        return window
    }

    private func window(on target: DiffTarget) -> DiffWindow? { windows.first { $0.session.id == target.id } }

    private func begin(_ window: DiffWindow) {
        window.session.onToggleFullScreen = { [weak self, weak window] in
            if let window { self?.toggleFill(window) }
        }
        // Once the menu that asked is done with its click or key press.
        window.session.onGoTo = { [weak self, weak window] target, stack in
            Task { if let window { self?.go(to: target, stack: stack, in: window) } }
        }
        window.session.start(refreshEvery: state.refreshMinutes)
    }

    private func go(to target: DiffTarget, stack: PullRequestStack?, in window: DiffWindow) {
        if let other = self.window(on: target) {
            open(target)
            if let stack { other.session.open(in: stack) }
            return
        }
        // Closed in the moment since.
        guard windows.contains(window) else { return }
        lastTarget = target
        let old = window.session
        Task { [weak window] in
            if let failure = await old.leave() { window?.session.show(GitFailure(failure)) }
        }
        let next = state.diffSession(for: target)
        if let stack { next.open(in: stack) }
        window.show(next)
        begin(window)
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
        if window.frame == screen {
            window.setFrame(window.smallFrame, display: true, animate: true)
        } else {
            window.smallFrame = window.frame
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
        (ordered.first ?? windows.first)?.makeKeyAndOrderFront(nil)
    }

    /// ⌘`. In the order they were opened, since going by what's in front
    /// would only ever swap the top two.
    func cycle(by step: Int) {
        let open = windows.filter { !$0.isMiniaturized }
        guard !open.isEmpty else { return }
        let next = open.firstIndex { $0.isKeyWindow }.map { ($0 + step + open.count) % open.count } ?? 0
        open[next].makeKeyAndOrderFront(nil)
    }

    var isEmpty: Bool { windows.isEmpty }

    func apply(_ theme: Theme) { windows.forEach { $0.apply(theme) } }

    // MARK: - Window events

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? DiffWindow else { return }
        let session = window.session
        Task { _ = await session.leave() }
        windows.removeAll { $0 == window }
        if windows.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    func windowDidResize(_ notification: Notification) { (notification.object as? DiffWindow)?.placeButtons() }
    func windowDidBecomeKey(_ notification: Notification) { (notification.object as? DiffWindow)?.placeButtons() }
    func windowDidExitFullScreen(_ notification: Notification) { (notification.object as? DiffWindow)?.placeButtons() }
}
