import SwiftUI

/// The stack, top to bottom as it's built, ending on the branch it lands on.
struct StackRail: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let stack: PullRequestStack

    var body: some View {
        // Only once merging is in question, so the rest stays calm.
        let landing = session.isMergeMenuOpen || session.isConfirmingMerge ? Set(session.landing.map(\.number)) : []
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "square.3.layers.3d").font(.system(size: 13, weight: .medium))
                Text("Stack").font(type.ui(13, .semibold))
                Text("\(stack.layers.count)").font(type.ui(13)).foregroundStyle(theme.faint).monospacedDigit()
                Spacer(minLength: 0)
                if session.details?.canMerge == true, stack.layers.contains(where: { $0.state == .open }) {
                    QuietButton(help: "The PRs stay open, just not tied together", action: session.unstack) { Text("Unstack") }.disabled(session.isBusy)
                }
            }
            .foregroundStyle(theme.text)
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .frame(height: 54)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(stack.layers.reversed()) { layer in
                            StackRow(layer: layer, isOn: layer.number == session.layer?.number, lands: landing.contains(layer.number)) { session.go(to: layer) }
                                .id(layer.number)
                        }
                        HStack(spacing: 11) {
                            Circle().strokeBorder(theme.faint, lineWidth: 2).frame(width: 10, height: 10).frame(width: 22)
                            Text(stack.base).font(type.ui(12.5)).foregroundStyle(theme.faint).lineLimit(1).truncationMode(.middle)
                        }
                        .padding(.leading, 8)
                        .padding(.top, 9)
                        .padding(.bottom, 14)
                    }
                    .padding(.horizontal, 10)
                }
                .scrollIndicators(.never)
                .onAppear { proxy.scrollTo(session.layer?.number, anchor: .center) }
            }
            if stack.layers.count > 1 {
                Text("\(session.settings.key(for: .olderCommit)) and \(session.settings.key(for: .newerCommit)) move down and up")
                    .font(type.ui(11.5)).foregroundStyle(theme.faint).padding(.horizontal, 18).padding(.vertical, 12)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.slot)
    }
}

private struct StackRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var hovering = false
    let layer: StackLayer
    let isOn: Bool
    let lands: Bool
    let action: () -> Void

    var body: some View {
        let color = theme.tag(lands ? 3 : layer.standing.slot)
        Button(action: action) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: lands ? "checkmark" : layer.standing.symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(lands ? theme.window : color.text)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(lands ? color.dot : color.fill))
                VStack(alignment: .leading, spacing: 2) {
                    Text(layer.title.withoutTicks).font(type.ui(13, .medium)).foregroundStyle(isOn ? theme.accentSoftText : theme.text)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text("#\(String(layer.number))").monospacedDigit()
                        Text(lands ? "Will merge" : layer.isStacked ? layer.standing.label : "Not in the stack").lineLimit(1)
                        if layer.unresolved > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "bubble.left").font(.system(size: 9, weight: .medium))
                                Text("\(layer.unresolved)").monospacedDigit()
                            }
                            .accessibilityLabel(plural(layer.unresolved, "open comment"))
                        }
                    }
                    .font(type.ui(12))
                    .foregroundStyle(theme.faint)
                }
                Spacer(minLength: 0)
            }
            .padding(EdgeInsets(top: 9, leading: 8, bottom: 9, trailing: 10))
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isOn ? theme.accentSoft : hovering ? theme.seg : .clear))
            .overlay(alignment: .topLeading) {
                // Down to the next dot, across the gap between the rows.
                (lands ? color.dot : theme.faint.opacity(0.35)).frame(width: 2).padding(EdgeInsets(top: 34, leading: 18, bottom: -6, trailing: 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// PRs that already build on each other, and the button that ties them.
struct StackOffer: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let stack: PullRequestStack

    var body: some View {
        let (isNew, count) = (stack.number == nil, stack.loose.count)
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                Image(systemName: "square.3.layers.3d").font(.system(size: 16, weight: .medium))
                VStack(alignment: .leading, spacing: 1) {
                    Text(isNew ? "These \(count) PRs build on each other" : count == 1 ? "#\(String(stack.loose[0].number)) builds on this stack" : "\(count) more PRs build on this stack")
                        .font(type.ui(13, .semibold))
                    Text(isNew ? "Make them a stack to see and merge them together" : "Add \(count == 1 ? "it" : "them") to merge everything together").font(type.ui(13))
                }
                Spacer(minLength: 8)
                if session.details?.canMerge == true {
                    FilledButton(title: isNew ? "Make a stack" : "Add to stack", isMain: true, action: session.makeStack).disabled(session.isBusy)
                }
            }
            if isNew {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(stack.layers.reversed()) { layer in
                        QuietButton(help: "Go to #\(layer.number)", isOn: layer.number == session.layer?.number, shrinks: true, action: { session.go(to: layer) }) {
                            Text("#\(String(layer.number))").monospacedDigit().opacity(0.75)
                            Text(layer.title.withoutTicks)
                        }
                    }
                }
                .padding(.leading, 19)
            }
        }
        .foregroundStyle(theme.accentSoftText)
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.accentSoft))
    }
}
