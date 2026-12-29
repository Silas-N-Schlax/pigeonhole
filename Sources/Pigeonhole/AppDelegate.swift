import AppKit
import PigeonholeCore
import PigeonholeDiff
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    private var state: AppState!
    private var statusItem: NSStatusItem!
    private var board: BoardWindow!
    private var settings: NSWindow?
    private var diffs: DiffWindows!
    /// When the board last hid itself on losing key. A click on the status
    /// item takes key first, so without this the click that should close
    /// the board would hide it and then open it straight back up.
    private var lastHiddenAt = Date.distantPast
    /// The app that was in front when the board opened, so closing the
    /// board on purpose hands focus back to it.
    private var previousApp: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = Self.buildMainMenu()
        state = AppState()
        diffs = DiffWindows(state) { [weak self] in self?.board?.isVisible ?? false }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = MarkImage.menuBar(dot: false)
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Pigeonhole"
        }

        board = makeBoardWindow()

        HotKeyCenter.shared.onPress = { [weak self] slot in
            switch slot {
            case .board: self?.toggleBoard(returningFocus: true)
            case .diffWindows: self?.diffs.toggle()
            }
        }
        HotKeyCenter.shared.register(state.hotKey, for: .board)
        state.onHotKeyChange = { HotKeyCenter.shared.register($0, for: .board) }
        HotKeyCenter.shared.register(state.diffs.hotKey, for: .diffWindows)
        state.diffs.onHotKeyChange = { HotKeyCenter.shared.register($0, for: .diffWindows) }
        state.onOpenDiff = { [weak self] target in
            self?.hideBoard()
            self?.diffs.open(target)
        }
        Task { CodeStyle.editorFamilies = await SyntaxHighlighter.shared.fontFamilies }
        state.onOpenSettings = { [weak self] in self?.showSettings() }

        watchBoardKeys()
        watchClicksAway()
        followState()
        state.start()
    }

    /// A click on the Dock icon, which is only there with diffs open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !diffs.isEmpty { diffs.bringForward() }
        return false
    }

    @objc private func nextWindow() { diffs.cycle(by: 1) }
    @objc private func previousWindow() { diffs.cycle(by: -1) }

    // MARK: - Board

    private func makeBoardWindow() -> BoardWindow {
        let root = ThemedRoot {
            BoardView(
                openSettings: { [weak self] in self?.showSettings() },
                close: { [weak self] in self?.hideBoard(returningFocus: true) }
            )
        }
        .environment(state)
        let window = BoardWindow(
            contentRect: NSRect(origin: .zero, size: AppConfig.Window.boardSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = NSHostingController(rootView: root)
        window.setContentSize(AppConfig.Window.boardSize)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.hidesOnDeactivate = false
        // Opening a diff hides the app for a moment, and the board has to
        // come up even if you ask for it then.
        window.canHide = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showStatusMenu()
        } else if Date().timeIntervalSince(lastHiddenAt) > 0.3 {
            toggleBoard()
        }
    }

    private func toggleBoard(returningFocus: Bool = false) {
        if board.isVisible { hideBoard(returningFocus: returningFocus) } else { showBoard() }
    }

    private func showBoard() {
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front == .current ? nil : front
        positionUnderStatusItem()
        state.boardDidOpen()
        NSApp.activate(ignoringOtherApps: true)
        board.makeKeyAndOrderFront(nil)
    }

    /// Only the shortcut and Escape return focus. Clicking away already
    /// put another app in front, and Settings wants it for itself.
    private func hideBoard(returningFocus: Bool = false) {
        board.orderOut(nil)
        if returningFocus, let previousApp, !previousApp.isTerminated {
            previousApp.activate()
        }
        previousApp = nil
    }

    /// A local monitor rather than SwiftUI's onKeyPress, which only hears
    /// keys while a view holds focus and loses Tab to focus navigation.
    /// Escape falls through to the board's exit command unless the shortcut
    /// palette is open, in which case it closes the palette.
    private func watchBoardKeys() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.boardTakes(event) ?? false }
            return handled ? nil : event
        }
    }

    private func boardTakes(_ event: NSEvent) -> Bool {
        guard keySource(of: event).goesToBoard(isShowing: board.isVisible) else { return false }
        let strayed = event.window !== board
        if strayed { board.makeKey() }
        if perform(event) { return true }
        // Escape and typing are the board's own views' to deal with, and
        // ⌘ keys the menu's.
        guard strayed, !event.modifierFlags.contains(.command) else { return false }
        board.sendEvent(event)
        return true
    }

    private func keySource(of event: NSEvent) -> KeySource {
        guard let window = event.window else { return .nowhere }
        if window === board { return .board }
        return window is DiffWindow ? .diff : .other
    }

    private func perform(_ event: NSEvent) -> Bool {
        if state.palette != nil {
            guard let key = PaletteKey(event: event) else { return false }
            state.handle(key)
            return true
        }
        if state.filterIndex != nil, let key = FilterKey(event: event) {
            state.handle(key)
            return true
        }
        guard let command = BoardCommand(event: event) else { return false }
        state.perform(command)
        return true
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === board else { return }
        clickedAway()
    }

    /// Losing key isn't enough to go by: a board that never got the
    /// keyboard has none to lose. Diff windows stay where they are.
    private func watchClicksAway() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedAway() }
        }
        NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            MainActor.assumeIsolated {
                if event.window is DiffWindow { self?.clickedAway() }
            }
            return event
        }
    }

    private func clickedAway() {
        guard board.isVisible else { return }
        lastHiddenAt = Date()
        hideBoard()
    }

    /// Centred under the status item, kept on the screen whose menu bar
    /// holds it.
    private func positionUnderStatusItem() {
        guard let buttonWindow = statusItem.button?.window,
              let screen = buttonWindow.screen ?? NSScreen.main else {
            board.center()
            return
        }
        let anchor = buttonWindow.frame
        let visible = screen.visibleFrame
        let width = board.frame.width
        let x = min(max(anchor.midX - width / 2, visible.minX + 8), visible.maxX - width - 8)
        board.setFrameTopLeftPoint(NSPoint(x: x, y: anchor.minY - AppConfig.Window.dropBelowMenuBar))
    }

    private func showStatusMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Refresh", action: #selector(refreshNow), keyEquivalent: "r").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Quit Pigeonhole",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        // Attach just for this click; left clicks still go to the board.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func refreshNow() {
        Task { await state.refresh() }
    }

    // MARK: - Settings

    @objc private func openSettings() {
        showSettings()
    }

    private func showSettings() {
        if settings == nil {
            let root = ThemedRoot { SettingsView() }.environment(state)
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = "Pigeonhole Settings"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.setContentSize(AppConfig.Window.settingsSize)
            window.center()
            window.setFrameAutosaveName("PigeonholeSettings")
            settings = window
            applyTheme(state.theme)
        }
        hideBoard()
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Following state

    /// AppKit pieces SwiftUI can't reach: the window chrome's appearance and
    /// the status item's dot. Re-arms itself after every change it sees.
    private func followState() {
        withObservationTracking {
            applyTheme(state.theme)
            let dot = state.showActionDot && state.needsActionCount > 0
            statusItem.button?.image = MarkImage.menuBar(dot: dot)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followState() }
        }
    }

    private func applyTheme(_ theme: Theme) {
        // Controls SwiftUI draws natively (switches, text fields, menus) take
        // light or dark from the window, not from our colors.
        let appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        board?.appearance = appearance
        settings?.appearance = appearance
        settings?.backgroundColor = theme.windowColor
        diffs.apply(theme)
    }

    // MARK: - Main menu

    /// An accessory app still needs a main menu for ⌘C/⌘V in text fields
    /// and ⌘W/⌘Q to work while one of its windows is key.
    private static func buildMainMenu() -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "About Pigeonhole",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Pigeonhole", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(
            withTitle: "Quit Pigeonhole",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        main.addItem(submenu: appMenu, title: "Pigeonhole")

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(submenu: editMenu, title: "Edit")

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Next Window", action: #selector(nextWindow), keyEquivalent: "`")
        windowMenu.addItem(withTitle: "Previous Window", action: #selector(previousWindow), keyEquivalent: "~")
        main.addItem(submenu: windowMenu, title: "Window")
        // Lists the open windows at the bottom, each by its branch.
        NSApp.windowsMenu = windowMenu

        return main
    }
}

/// Borderless so the board reads as a dropdown rather than a window, but a
/// borderless window refuses key by default, and the board needs key for
/// Escape and for hiding when you click away. A panel that doesn't activate
/// the app gets the keyboard even when macOS is slow to bring us forward,
/// or won't.
final class BoardWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private extension NSMenu {
    func addItem(submenu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}
