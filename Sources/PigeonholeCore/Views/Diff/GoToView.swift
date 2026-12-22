import SwiftUI

/// ⌘K. Pressing ? shows the same list with only the shortcuts in it.
struct GoToView: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @FocusState private var isFocused: Bool
    @Bindable var session: DiffSession

    var body: some View {
        let rows = session.menuRows
        SheetScrim(close: { session.overlay = nil }, alignment: .top, top: 88) {
            VStack(spacing: 0) {
                TextField(session.overlay == .shortcuts ? "Search shortcuts" : "Go to…", text: $session.menu.query)
                    .textFieldStyle(.plain)
                    .font(type.ui(16))
                    .focused($isFocused)
                    .padding(.horizontal, 20)
                    .frame(height: 52)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                if let section = row.section, index == 0 || rows[index - 1].section != section {
                                    Text(section).font(type.ui(11.5)).foregroundStyle(theme.faint)
                                        .padding(EdgeInsets(top: 12, leading: 12, bottom: 5, trailing: 12))
                                }
                                button(row, isOn: index == session.menu.index).onHover { if $0 { session.menu.index = index } }
                            }
                            if rows.isEmpty {
                                Text(session.menu.query.isEmpty ? "Nowhere else to go yet" : "Nothing matches")
                                    .font(type.ui(13)).foregroundStyle(theme.faint).frame(maxWidth: .infinity).padding(.vertical, 26)
                            }
                        }
                        .padding(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
                    }
                    .scrollIndicators(.never)
                    .frame(maxHeight: AppConfig.Diff.menuListHeight)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: session.menu.index) { _, index in
                        if rows.indices.contains(index) { proxy.scrollTo(rows[index].id) }
                    }
                }
            }
            .frame(width: AppConfig.Diff.menuWidth)
        }
        .onAppear { isFocused = true }
        .onChange(of: session.menu.query) { session.menu.index = 0 }
    }

    private func button(_ row: GoToMenu.Row, isOn: Bool) -> some View {
        Button { session.run(row) } label: {
            HStack(spacing: 10) {
                Text(row.title).foregroundStyle(isOn ? theme.accentSoftText : theme.text).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 4)
                if row.isDirty { Dot(color: theme.tag(2).dot).accessibilityLabel("Has uncommitted files") }
                if let keys = row.keys { Text(keys).font(type.ui(12.5)).foregroundStyle(theme.faint) }
                else { Text(row.detail).font(type.ui(12.5)).foregroundStyle(theme.faint).lineLimit(1).truncationMode(.head) }
            }
            .font(type.ui(13.5))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isOn ? theme.accentSoft : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(row.id)
    }
}
