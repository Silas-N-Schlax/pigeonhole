import PigeonholeDiff
import SwiftUI

/// Heads the side panel: what the files under it are from, and the menu to
/// change that.
struct ScopeButton: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var hovering = false
    let session: DiffSession

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppConfig.Radius.row, style: .continuous)
        let isOpen = session.overlay == .scope
        let uncommitted = session.status?.fileCount ?? 0
        let isWaiting = !session.isUncommitted && uncommitted > 0
        let hint = "What to look at (\(session.settings.key(for: .scopes)))" + (isWaiting ? ". \(plural(uncommitted, "file")) not committed" : "")
        Button { session.perform(.scopes) } label: {
            HStack(spacing: 7) {
                Text(title).font(type.ui(13, .semibold)).foregroundStyle(theme.text)
                Spacer(minLength: 4)
                if isWaiting { Dot(color: theme.tag(2).dot, size: 6) }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(theme.faint)
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: AppConfig.Diff.scopeButtonHeight)
            .background(shape.fill(theme.control))
            .overlay(shape.strokeBorder(hovering || isOpen ? theme.ringStrong : theme.ring))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .help(hint)
        .accessibilityLabel("\(title). \(hint)")
    }

    private var title: String {
        switch session.scope {
        case .uncommitted: "Uncommitted"
        case .everything: session.everythingTitle
        case .commit: session.pickedCommit?.subject ?? "Commit"
        }
    }
}

/// Uncommitted work, the whole PR, or any one commit. Typing finds a commit.
struct ScopeMenu: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @FocusState private var isFocused: Bool
    @Bindable var session: DiffSession

    var body: some View {
        let rows = session.menuRows
        ZStack(alignment: .topLeading) {
            ClickAway { session.overlay = nil }
            DropPanel(width: AppConfig.Diff.scopeMenuWidth) {
                TextField("Find a commit", text: $session.menu.query)
                    .textFieldStyle(.plain)
                    .font(type.ui(13.5))
                    .focused($isFocused)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                theme.line.frame(height: 1).padding(.horizontal, 10).padding(.bottom, 5)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                if let section = row.section, index == 0 || rows[index - 1].section != section {
                                    Text(section).font(type.ui(11.5)).foregroundStyle(theme.faint)
                                        .padding(EdgeInsets(top: 10, leading: 10, bottom: 4, trailing: 10))
                                }
                                ScopeRow(session: session, row: row, isLit: index == session.menu.index)
                                    .onHover { if $0 { session.menu.index = index } }
                                    .id(row.id)
                            }
                            if rows.isEmpty {
                                Text("No commit matches").font(type.ui(13)).foregroundStyle(theme.faint).frame(maxWidth: .infinity).padding(.vertical, 22)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .frame(maxHeight: AppConfig.Diff.menuListHeight)
                    .fixedSize(horizontal: false, vertical: true)
                    .onAppear { if rows.indices.contains(session.menu.index) { proxy.scrollTo(rows[session.menu.index].id) } }
                    .onChange(of: session.menu.index) { _, index in
                        if rows.indices.contains(index) { proxy.scrollTo(rows[index].id) }
                    }
                }
            }
            .padding(.leading, 8)
            .padding(.top, 8 + AppConfig.Diff.scopeButtonHeight + 4)
        }
        .onAppear { isFocused = true }
        .onChange(of: session.menu.query) { session.menu.index = 0 }
    }
}

private struct ScopeRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let row: GoToMenu.Row
    let isLit: Bool

    var body: some View {
        let isOn = row.scope == session.scope
        Button { session.run(row) } label: {
            HStack(spacing: 9) {
                mark
                Text(row.title)
                    .fontWeight(isOn ? .semibold : .regular)
                    .foregroundStyle(isLit ? theme.accentSoftText : theme.text)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(row.detail).font(type.ui(12)).monospacedDigit().foregroundStyle(theme.faint)
                if let key { Text(key).font(type.ui(12)).foregroundStyle(theme.faint) }
            }
            .font(type.ui(13))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isLit ? theme.accentSoft : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(commit.map { $0.isPushed ? $0.subject : "\($0.subject) (not pushed)" } ?? "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var commit: Commit? {
        guard case .commit(let id) = row.scope else { return nil }
        return session.history.first { $0.id == id }
    }

    private var key: String? {
        switch row.scope {
        case .uncommitted: session.settings.key(for: .changes)
        case .everything: session.settings.key(for: .history)
        default: nil
        }
    }

    /// Filled once it's on GitHub, hollow until then, gray when it was
    /// there before this branch.
    @ViewBuilder private var mark: some View {
        if let commit {
            Circle()
                .strokeBorder(commit.isOwn ? theme.accent : theme.faint, lineWidth: 1.5)
                .background(Circle().fill(!commit.isPushed ? .clear : commit.isOwn ? theme.accent : theme.faint))
                .frame(width: 8, height: 8)
                .accessibilityLabel(commit.isPushed ? "Pushed" : "Not pushed")
        }
    }
}
