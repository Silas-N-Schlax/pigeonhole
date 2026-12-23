import AppKit
import SwiftUI

/// A text box that grows with what you write, then scrolls. AppKit's own,
/// since SwiftUI's can't say where the cursor is, which bold needs.
struct TextBox: NSViewRepresentable {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @Binding var text: String
    var isFocused: Binding<Bool> = .constant(false)
    /// Each new value moves the cursor in, or back out if it's in already.
    var focusToken = 0
    /// Asked for before the box was there to take the cursor.
    var startsFocused = false
    var minimum: CGFloat = 19
    var maximum: CGFloat = 210
    var editing: TextBoxEditing?
    var submit: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = SubmittingTextView()
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        context.coordinator.token = focusToken
        editing?.view = view
        if startsFocused { DispatchQueue.main.async { view.window?.makeFirstResponder(view) } }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? SubmittingTextView else { return }
        context.coordinator.parent = self
        view.submit = submit
        view.format = { [weak editing] in editing?.apply($0) }
        view.onFocus = { [isFocused] focused in
            DispatchQueue.main.async { if isFocused.wrappedValue != focused { isFocused.wrappedValue = focused } }
        }
        view.font = .systemFont(ofSize: 13 * type.size.scale)
        view.textColor = NSColor(theme.text)
        view.insertionPointColor = NSColor(theme.accent)
        if view.string != text {
            view.string = text
            view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        editing?.view = view
        if context.coordinator.token != focusToken {
            context.coordinator.token = focusToken
            DispatchQueue.main.async {
                guard let window = view.window else { return }
                window.makeFirstResponder(window.firstResponder === view ? nil : view)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let font = NSFont.systemFont(ofSize: 13 * type.size.scale)
        let shown = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        let height = (shown as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]
        ).height
        return CGSize(width: width, height: min(max(ceil(height) + 2, minimum), maximum))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TextBox
        var token = 0

        init(_ parent: TextBox) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }
}

/// Lets the buttons beside a box reach the text in it.
@MainActor
final class TextBoxEditing {
    weak var view: NSTextView?

    func apply(_ format: MarkdownEditing) {
        guard let view else { return }
        let change = format.apply(to: view.string, selection: view.selectedRange())
        guard view.shouldChangeText(in: change.range, replacementString: change.replacement) else { return }
        view.replaceCharacters(in: change.range, with: change.replacement)
        view.didChangeText()
        view.setSelectedRange(change.selection)
        view.window?.makeFirstResponder(view)
    }
}

final class SubmittingTextView: NSTextView {
    var submit: () -> Void = {}
    var format: (MarkdownEditing) -> Void = { _ in }
    var onFocus: (Bool) -> Void = { _ in }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}": submit()
        case "b": format(.bold)
        case "i": format(.italic)
        case "e": format(.code)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    /// Leaving the window doesn't count as resigning to AppKit.
    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil { onFocus(false) }
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus(true) }
        return took
    }

    override func resignFirstResponder() -> Bool {
        let gave = super.resignFirstResponder()
        if gave { onFocus(false) }
        return gave
    }
}

/// The frame around a box: a ring that lights up while you're in it.
struct FieldFrame: ViewModifier {
    @Environment(\.theme) private var theme
    let isFocused: Bool
    var warning: Color?

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .card(radius: 9, highlighted: isFocused, warning: warning)
    }
}
