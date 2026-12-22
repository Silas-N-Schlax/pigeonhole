import AppKit
import Carbon.HIToolbox
import PigeonholeDiff
import SwiftUI

/// Click a key to change it.
struct KeyRecorder: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var recording = false
    @State private var monitor: Any?
    /// Only one listens at a time.
    @MainActor private static var stopListening: () -> Void = {}
    let label: String
    /// False when the key can't be used here, so it keeps listening.
    let take: (NSEvent) -> Bool

    var body: some View {
        Button { recording ? stop() : start() } label: {
            Text(recording ? "Type a shortcut…" : label)
                .font(type.ui(12.5, .semibold))
                .foregroundStyle(recording ? theme.accentSoftText : theme.text)
                .padding(.horizontal, 12)
                .frame(minWidth: 70, minHeight: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(recording ? theme.accentSoft : theme.control))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(recording ? theme.accent : theme.ringStrong))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Click, then press the keys. Escape cancels.")
        .onDisappear(perform: stop)
        // Closing the window doesn't take the view down with it.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        Self.stopListening()
        Self.stopListening = stop
        recording = true
        HotKeyCenter.shared.suspend()
        let window = NSApp.keyWindow
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.window === window else {
                stop()
                return event
            }
            if event.keyCode == UInt16(kVK_Escape) || take(event) { stop() }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording else { return }
        recording = false
        HotKeyCenter.shared.resume()
    }
}

struct ShortcutsPane: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    /// Says what a key was swapped with, or why it wouldn't do.
    @State private var note: String?

    /// macOS and text boxes need these, and Space always stages.
    private static let reserved: Set<String> = ["⌘Q", "⌘W", "⌘C", "⌘V", "⌘X", "⌘A", "⌘H", "⌘M", "Space", "⇥", "↩", "⌘,"]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("From any app") {
                row("Show or hide the board") { global(\.hotKey, other: state.diffs.hotKey) { state.hotKey = $0 } }
                theme.cardLine.frame(height: 1)
                row("Show or hide diff windows") { global(\.diffs.hotKey, other: state.hotKey) { state.diffs.hotKey = $0 } }
            }
            ForEach(DiffCommandGroup.allCases, id: \.self) { group in
                section(group.rawValue) {
                    let commands = DiffCommand.allCases.filter { $0.group == group }
                    ForEach(commands, id: \.self) { command in
                        if command != commands.first { theme.cardLine.frame(height: 1) }
                        row(command.title, isChanged: state.diffs.shortcuts.changed[command] != nil, reset: { if !isGlobal(command.standard) { state.diffs.resetShortcut(command) } }) {
                            KeyRecorder(label: state.diffs.key(for: command)) { take($0, for: command) }
                        }
                    }
                }
            }
            HStack {
                Text(note ?? "Click a key to change it. Taking one that’s in use swaps the two.")
                    .font(type.ui(11.5))
                    .foregroundStyle(theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reset all") {
                    state.diffs.resetAllShortcuts()
                    state.hotKey = .standard
                    note = nil
                }
                .buttonStyle(.plain)
                .font(type.ui(12, .medium))
                .foregroundStyle(theme.accent)
                .disabled(!state.diffs.shortcuts.isCustomized && state.diffs.hotKey == .diffWindows && state.hotKey == .standard)
            }
        }
    }

    private func isGlobal(_ key: KeyCombo) -> Bool {
        guard [state.hotKey, state.diffs.hotKey].map(\.combo).contains(key) else { return false }
        note = "\(key) already works from any app, so it can’t mean something else here."
        return true
    }

    private func take(_ event: NSEvent, for command: DiffCommand) -> Bool {
        guard let key = KeyCombo(event: event) else { return false }
        guard !Self.reserved.contains(key.text) else {
            note = "\(key) is taken by macOS or text boxes. Try another."
            return false
        }
        guard !isGlobal(key) else { return false }
        let swapped = state.diffs.setShortcut(key, for: command)
        note = swapped.map { "“\($0.title)” is now \(state.diffs.key(for: $0))." }
        return true
    }

    private func global(_ path: KeyPath<AppState, HotKey>, other: HotKey, set: @escaping (HotKey) -> Void) -> some View {
        KeyRecorder(label: state[keyPath: path].display) { event in
            guard let key = HotKey(event: event) else {
                note = "A shortcut for every app needs ⌘, ⌥ or ⌃ in it."
                return false
            }
            guard key != other else {
                note = "\(key.display) is already the other one."
                return false
            }
            if let command = state.diffs.shortcuts.command(for: key.combo) {
                note = "\(key.display) is “\(command.title)” in diff windows. Try another."
                return false
            }
            set(key)
            note = nil
            return true
        }
    }

    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title)
            VStack(spacing: 0) { rows() }.card()
        }
    }

    private func row(_ title: String, isChanged: Bool = false, reset: @escaping () -> Void = {}, @ViewBuilder key: () -> some View) -> some View {
        HStack(spacing: 6) {
            Text(title).font(type.ui(13)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if isChanged { SmallButton(symbol: "arrow.uturn.backward", help: "Back to the default", action: reset) }
            key()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 40)
    }
}

/// The diff window's part of General.
struct DiffSettingsSection: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type

    var body: some View {
        @Bindable var diffs = state.diffs
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Clicking a card")
            SegmentedControl(
                items: [SegmentItem(id: CardClick.diff, label: "Opens the diff"), SegmentItem(id: .gitHub, label: "Opens GitHub, copies the branch")],
                selection: $diffs.click
            )
            Text("Hold ⌘ while you click, or press ⌘↩, for the other one.").font(type.ui(11.5)).foregroundStyle(theme.faint)
        }
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Merge with")
            SegmentedControl(
                items: [SegmentItem(id: MergeMethod.squash, label: "Squash"), SegmentItem(id: .merge, label: "Merge commit"), SegmentItem(id: .rebase, label: "Rebase")],
                selection: $diffs.mergeMethod
            )
        }
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Long lines")
            SegmentedControl(
                items: [SegmentItem(id: false, label: "Scroll sideways"), SegmentItem(id: true, label: "Wrap")], selection: $diffs.wraps
            )
        }
    }
}
