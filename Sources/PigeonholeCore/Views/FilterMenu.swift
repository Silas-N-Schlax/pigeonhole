import SwiftUI

/// Says what's picked, and opens the menu to change it.
struct FilterButton: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type

    var body: some View {
        Button { state.perform(.showFilters) } label: {
            HStack(spacing: 6) {
                HStack(spacing: -2) {
                    ForEach(state.activeFilterTags.prefix(3)) { Dot(color: theme.tag($0.colorSlot).dot, size: 6) }
                }
                Text(state.filterLabel).font(type.ui(12.5)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(theme.faint)
            }
            .foregroundStyle(theme.text)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.control)
                    .shadow(color: theme.lift, radius: 1, y: 1)
            )
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.ring))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .fixedSize()
        .help("Filter by owners and tags (F). ⌫ clears.")
        .accessibilityLabel("Filter: \(state.filterLabel)")
    }
}

/// Stays open while you pick, which a native menu won't. It's drawn on the
/// board since a popover would take key status, and the board hides when it
/// loses that.
struct FilterMenu: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type

    var body: some View {
        let options = state.filterOptions
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(options.enumerated()), id: \.element) { index, option in
                            if let heading = heading(at: index, in: options) {
                                Text(heading)
                                    .font(type.ui(11, .semibold))
                                    .foregroundStyle(theme.faint)
                                    .padding(EdgeInsets(top: 8, leading: 8, bottom: 3, trailing: 8))
                            }
                            FilterRow(option: option, isLit: index == state.filterIndex)
                                .onHover { if $0 { state.filterIndex = index } }
                        }
                    }
                    .padding(AppConfig.Board.paletteInset)
                }
                .scrollIndicators(.never)
                .frame(maxHeight: AppConfig.Board.filterMenuHeight)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: state.filterIndex) { _, index in
                    if let index, options.indices.contains(index) { proxy.scrollTo(options[index]) }
                }
            }
            theme.line.frame(height: 1)
            Button { state.perform(.clearFilters) } label: {
                HStack {
                    Text("Clear filters").font(type.ui(12.5))
                    Spacer(minLength: 8)
                    KeyCap("⌫")
                }
                .foregroundStyle(state.filter.isEmpty ? theme.faint : theme.text)
                .padding(.leading, AppConfig.Board.paletteInset + 8)
                .padding(.trailing, 10)
                .frame(height: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(state.filter.isEmpty)
        }
        .frame(width: AppConfig.Board.filterMenuWidth)
        .background(
            RoundedRectangle(cornerRadius: AppConfig.Radius.palette, style: .continuous)
                .fill(theme.window)
                .shadow(color: .black.opacity(theme.isDark ? 0.5 : 0.16), radius: 18, y: 10)
        )
        .overlay(RoundedRectangle(cornerRadius: AppConfig.Radius.palette, style: .continuous).strokeBorder(theme.ringStrong))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filters")
    }

    private func heading(at index: Int, in options: [FilterOption]) -> String? {
        if index == 0 { return "Owners" }
        guard case .tag = options[index], case .owner = options[index - 1] else { return nil }
        return "Tags"
    }
}

private struct FilterRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let option: FilterOption
    let isLit: Bool

    var body: some View {
        let isOn = state.filter.has(option)
        Button { state.filter.toggle(option) } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(isOn ? theme.accent : theme.control)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(isOn ? .clear : theme.ringStrong))
                    .overlay {
                        if isOn { Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(theme.window) }
                    }
                    .frame(width: 15, height: 15)
                if let color { Dot(color: color) }
                Text(state.title(of: option))
                    .foregroundStyle(isLit ? theme.accentSoftText : theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text("\(state.count(option))").font(type.ui(11.5)).monospacedDigit().foregroundStyle(theme.faint)
            }
            .font(type.ui(13))
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: AppConfig.Radius.paletteRow, style: .continuous).fill(isLit ? theme.accentSoft : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(option)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var color: Color? {
        guard case .tag(.tag(let id)) = option else { return nil }
        return state.tags.first { $0.id == id }.map { theme.tag($0.colorSlot).dot }
    }
}
