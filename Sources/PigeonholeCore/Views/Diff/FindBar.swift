import AppKit
import SwiftUI

/// ⌘F: a box over the code's top corner, out of the way of what it finds.
struct FindBar: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @FocusState private var isFocused: Bool
    let session: DiffSession

    var body: some View {
        let settings = session.settings
        let isEmpty = session.find?.matches.isEmpty != false
        HStack(spacing: 2) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.faint)
            TextField("Find", text: Binding(get: { session.find?.query ?? "" }, set: { session.search(for: $0) }))
                .textFieldStyle(.plain)
                .font(type.ui(13))
                .foregroundStyle(theme.text)
                .focused($isFocused)
                .padding(.horizontal, 6)
            Text(count).font(type.ui(12)).monospacedDigit().foregroundStyle(theme.faint).fixedSize().padding(.trailing, 4)
            SmallButton(symbol: "chevron.up", help: "Previous match (\(settings.key(for: .previousMatch)))") { session.perform(.previousMatch) }
                .disabled(isEmpty)
            SmallButton(symbol: "chevron.down", help: "Next match (\(settings.key(for: .nextMatch)))") { session.perform(.nextMatch) }
                .disabled(isEmpty)
            SmallButton(symbol: "xmark", help: "Close (esc)") { session.closeFind() }
        }
        .padding(.leading, 11)
        .padding(.trailing, 5)
        .frame(width: AppConfig.Diff.findWidth, height: 36)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.control).shadow(color: .black.opacity(0.25), radius: 10, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.ringStrong))
        .padding(.top, 8)
        .padding(.trailing, 22)
        .onAppear(perform: focus)
        .onChange(of: session.find?.focus) { focus() }
        .onChange(of: isFocused) { _, isOn in session.isTypingFind = isOn }
        .onDisappear {
            session.isTypingFind = false
            // Leaves the keys with the window once the box is gone.
            if NSApp.keyWindow?.firstResponder is NSTextView { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
    }

    private var count: String {
        guard let find = session.find, !find.query.isEmpty else { return "" }
        guard !find.matches.isEmpty else { return "None" }
        return find.index.map { "\($0 + 1) of \(find.matches.count)" } ?? "\(find.matches.count) found"
    }

    /// Later, because closing ⌘K takes the cursor away in the same moment.
    private func focus() {
        DispatchQueue.main.async {
            isFocused = true
            DispatchQueue.main.async {
                (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil)
            }
        }
    }
}
