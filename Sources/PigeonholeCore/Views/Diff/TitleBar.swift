import AppKit
import SwiftUI

/// What macOS is set to do when you double-click a title bar.
enum TitleBarDoubleClick {
    case fill, minimize, nothing

    init(setting: String?) {
        switch setting {
        case "Minimize": self = .minimize
        case "None": self = .nothing
        default: self = .fill
        }
    }

    static var current: Self { Self(setting: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")) }
}

/// Goes behind the header, which covers the real title bar and so has to
/// move the window and answer a double-click in its place.
struct TitleBar: NSViewRepresentable {
    let fill: () -> Void

    func makeNSView(context: Context) -> TitleBarView { TitleBarView() }
    func updateNSView(_ view: TitleBarView, context: Context) { view.fill = fill }
}

final class TitleBarView: NSView {
    var fill: () -> Void = {}

    /// Otherwise macOS starts a drag itself and the second click is lost.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 { window?.performDrag(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 2, window?.styleMask.contains(.fullScreen) == false else { return }
        switch TitleBarDoubleClick.current {
        case .fill: fill()
        case .minimize: window?.miniaturize(nil)
        case .nothing: break
        }
    }
}
