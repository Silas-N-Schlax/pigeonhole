import SwiftUI

/// Text you can press, with a soft fill once the pointer's on it.
struct QuietButton<Label: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var hovering = false
    var help = ""
    var isOn = false
    /// Lets a long label shorten rather than push its neighbors out.
    var shrinks = false
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) { label }
                .font(type.ui(13, .medium))
                .foregroundStyle(isOn ? theme.accentSoftText : hovering ? theme.text : theme.dim)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: AppConfig.Radius.row, style: .continuous)
                        .fill(isOn ? theme.accentSoft : hovering ? theme.seg : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .fixedSize(horizontal: !shrinks, vertical: true)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The little buttons on file rows and in corners.
struct SmallButton: View {
    @Environment(\.theme) private var theme
    @State private var hovering = false
    let symbol: String
    let help: String
    var isDanger = false
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn ? theme.accentSoftText : hovering ? (isDanger ? theme.danger : theme.text) : theme.faint)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isOn ? theme.accentSoft : hovering ? theme.segOn : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

struct FilledButton: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false
    let title: String
    var isMain = false
    var hint: String?
    var height: CGFloat = 30
    var isWide = false
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppConfig.Radius.button, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).font(type.ui(13, isMain ? .semibold : .medium)).lineLimit(1)
                if let hint {
                    Spacer(minLength: 4)
                    Text(hint).font(type.ui(12, .medium)).opacity(0.6)
                }
            }
            .foregroundStyle(isMain ? theme.accentText : theme.text)
            .padding(.horizontal, 13)
            .frame(maxWidth: isWide ? .infinity : nil)
            .frame(height: height)
            .background(shape.fill(isMain ? theme.accent : theme.control))
            .overlay(shape.strokeBorder(isMain ? .clear : hovering ? theme.ringStrong : theme.ring))
            .brightness(isMain && hovering && isEnabled ? 0.05 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { hovering = $0 }
    }
}

/// The dimmed window behind a sheet. A click outside closes it.
struct SheetScrim<Content: View>: View {
    @Environment(\.theme) private var theme
    let close: () -> Void
    var alignment: Alignment = .center
    var top: CGFloat = 28
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: alignment) {
            theme.scrim.ignoresSafeArea().allowsHitTesting(false)
            ClickAway(action: close)
            content
                .background(theme.window)
                .clipShape(RoundedRectangle(cornerRadius: AppConfig.Radius.sheet, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AppConfig.Radius.sheet, style: .continuous).strokeBorder(theme.ringStrong))
                .shadow(color: .black.opacity(0.4), radius: 30, y: 16)
                .padding([.horizontal, .bottom], 28)
                .padding(.top, top)
        }
    }
}

/// Everything behind an open menu, so a click there closes it. A button,
/// since a tap gesture goes unheard over the scrolling panels.
struct ClickAway: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Close menu")
    }
}

/// A menu that hangs off a button.
struct DropPanel<Content: View>: View {
    @Environment(\.theme) private var theme
    let width: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(6)
            .frame(width: width)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.control).shadow(color: .black.opacity(0.35), radius: 22, y: 12))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.ringStrong))
    }
}

/// A row in one of those menus: what it does, and what that means.
struct DropRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false
    let symbol: String
    let title: String
    var lines: [String] = []
    var hint: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(type.ui(13, .medium))
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(type.ui(12)).foregroundStyle(theme.faint).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let hint { Text(hint).font(type.ui(12)).foregroundStyle(theme.faint) }
            }
            .foregroundStyle(isEnabled ? theme.text : theme.faint)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering && isEnabled ? theme.segOn : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct LineCounts: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let additions: Int
    let deletions: Int

    var body: some View {
        HStack(spacing: 4) {
            if additions > 0 { Text("+\(additions)").foregroundStyle(theme.added) }
            if deletions > 0 { Text("−\(deletions)").foregroundStyle(theme.removed) }
        }
        .font(type.ui(12))
        .monospacedDigit()
    }
}
