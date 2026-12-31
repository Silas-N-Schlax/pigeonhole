import PigeonholeDiff
import SwiftUI

/// Whether it can merge, and the button. In a stack that means this PR and
/// everything under it.
struct MergeFooter: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @FocusState private var isNaming: Bool
    @Bindable var session: DiffSession
    let pr: PullRequestDetails

    var body: some View {
        Group {
            if session.isMergingStack {
                merging
            } else if session.isConfirmingMerge, session.isStacked, !session.landing.isEmpty {
                confirmStack
            } else if session.isConfirmingMerge, pr.readiness.isReady {
                confirm
            } else if session.isStacked, pr.state == .open {
                stackSummary
            } else {
                summary
            }
        }
        .padding(EdgeInsets(top: 14, leading: 28, bottom: 14, trailing: 16))
        .overlay(alignment: .top) { theme.line.frame(height: 1) }
    }

    // MARK: - One PR

    private var summary: some View {
        let ready = pr.readiness
        let isMerged = pr.state == .merged
        let slot = ready.isReady ? 3 : isMerged ? 6 : pr.state == .closed || pr.checks == .failing || pr.reviewDecision == .changesRequested ? 0 : 2
        return row(symbol: ready.isReady ? "checkmark" : isMerged ? "arrow.triangle.merge" : "minus", slot: slot, title: ready.title, reason: ready.reason) {
            if ready.isReady { mergeButton(session.mergeMethod.title, hasMenu: pr.methods.count > 1) { session.startMerge() } }
            if let action = session.branchAction { BranchButton(session: session, action: action, name: pr.head) }
            if isMerged {
                if session.isStacked, let next = session.stack?.layers.first(where: { $0.state == .open }) {
                    FilledButton(title: "Go to #\(next.number)", height: 34) { session.go(to: next) }
                } else {
                    FilledButton(title: "Done", height: 34) { session.overlay = nil }
                }
            } else if session.canMarkReady { ReadyButton(session: session, height: 34) }
        }
    }

    private var confirm: some View {
        let (method, commits) = (session.mergeMethod, plural(pr.commitCount, "commit"))
        return VStack(alignment: .leading, spacing: 10) {
            switch method {
            case .squash: Text("\(commits) will land on \(pr.base) as")
            case .merge: Text("\(commits) will land on \(pr.base), with a merge commit called")
            case .rebase: Text("\(commits) will be replayed onto \(pr.base), names and all")
            }
            if method != .rebase {
                TextField("Title", text: $session.mergeTitle)
                    .textFieldStyle(.plain)
                    .foregroundStyle(theme.text)
                    .focused($isNaming)
                    .modifier(FieldFrame(isFocused: isNaming))
                    .onAppear { isNaming = true }
                    .onSubmit(merge)
            }
            HStack(spacing: 8) {
                Spacer()
                QuietButton(action: { session.isConfirmingMerge = false }) { Text("Cancel") }
                FilledButton(title: method.title, isMain: true, height: 34, action: merge).disabled(session.isBusy)
            }
        }
        .font(type.ui(13))
        .foregroundStyle(theme.faint)
    }

    private func merge() {
        guard !session.isBusy else { return }
        session.pending += 1
        Task {
            defer { session.pending -= 1 }
            if await session.merge(title: session.mergeTitle) { session.isConfirmingMerge = false }
        }
    }

    // MARK: - A stack

    private var stackSummary: some View {
        let (landing, blocker, below) = (session.landing, session.landingBlocker, session.readyBelow)
        let isReady = blocker == nil && pr.canMerge
        return row(
            symbol: isReady ? "checkmark" : "minus", slot: isReady ? 3 : session.layer?.standing.slot == 0 ? 0 : 2,
            title: !isReady ? "Not ready yet" : landing.count == 1 ? "Ready to merge" : "\(landing.count) PRs ready to merge",
            reason: blocker ?? (pr.canMerge ? landing.count == 1 ? pr.readiness.reason : "This one and \(plural(landing.count - 1, "PR")) under it" : "You can’t merge in this repo")
        ) {
            if isReady {
                mergeButton(session.mergeMethod.title + (landing.count > 1 ? " \(landing.count)" : ""), hasMenu: true) { session.startStackMerge() }
            } else {
                if pr.canMerge, let top = below.last {
                    FilledButton(title: below.count == 1 ? "Merge #\(top.number)" : "Merge the \(below.count) ready", height: 34) { session.startStackMerge(upTo: top.number) }
                        .disabled(session.isBusy)
                        .help("Merges up to #\(top.number) and leaves the rest open")
                }
                if session.canMarkReady { ReadyButton(session: session, height: 34) }
            }
        }
    }

    private var confirmStack: some View {
        let landing = session.landing
        let left = (session.stack?.layers ?? []).filter { layer in layer.state == .open && layer.isStacked && !landing.contains { $0.number == layer.number } }.count
        let count = landing.count
        return VStack(alignment: .leading, spacing: 10) {
            Text(count == 1 ? "This lands on \(session.stack?.base ?? "")" : "These \(count) land on \(session.stack?.base ?? ""), in this order")
                .font(type.ui(13, .semibold)).foregroundStyle(theme.text)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(landing.enumerated()), id: \.element.id) { index, layer in
                        HStack(spacing: 9) {
                            Text("\(index + 1)").foregroundStyle(theme.faint).frame(minWidth: 14, alignment: .trailing)
                            Text(layer.title.withoutTicks).foregroundStyle(theme.text)
                            Text("#\(String(layer.number))").foregroundStyle(theme.faint)
                        }
                        .monospacedDigit()
                        .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 170)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if left > 0 {
                    Text(left == 1 ? "The one above stays open and moves onto \(session.stack?.base ?? "")" : "The \(left) above stay open and move onto \(session.stack?.base ?? "")").lineLimit(2)
                }
                Spacer(minLength: 8)
                QuietButton(action: { (session.isConfirmingMerge, session.mergeUpTo) = (false, nil) }) { Text("Cancel") }
                FilledButton(title: session.mergeMethod.title + (count > 1 ? " \(count) PRs" : ""), isMain: true, height: 34) { session.mergeStack() }
                    .disabled(session.isBusy)
            }
        }
        .font(type.ui(13))
        .foregroundStyle(theme.faint)
    }

    private var merging: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("Merging \(plural(session.landing.count, "PR"))").font(type.ui(13, .semibold)).foregroundStyle(theme.text)
                Text("GitHub merges all of them or none").font(type.ui(13)).foregroundStyle(theme.faint)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Shared

    private func row<Trailing: View>(symbol: String, slot: Int, title: String, reason: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(theme.tag(slot).text)
                .frame(width: 32, height: 32)
                .background(Circle().fill(theme.tag(slot).fill))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(type.ui(13, .semibold)).foregroundStyle(theme.text)
                Text(reason).font(type.ui(13)).foregroundStyle(theme.faint).lineLimit(2)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { trailing() }
        }
    }

    private func mergeButton(_ title: String, hasMenu: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 1) {
            Button(action: action) {
                Text(title).font(type.ui(13, .semibold)).monospacedDigit().padding(.horizontal, 15).frame(height: 34)
                    .background(UnevenRoundedRectangle(topLeadingRadius: 9, bottomLeadingRadius: 9, bottomTrailingRadius: hasMenu ? 0 : 9, topTrailingRadius: hasMenu ? 0 : 9, style: .continuous).fill(theme.accent))
                    .contentShape(Rectangle())
            }
            if hasMenu {
                Button { session.isMergeMenuOpen.toggle() } label: {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).padding(.horizontal, 10).frame(height: 34)
                        .background(UnevenRoundedRectangle(bottomTrailingRadius: 9, topTrailingRadius: 9, style: .continuous).fill(theme.accent))
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(session.isStacked ? "How much to merge, and how" : "Other ways to merge")
            }
        }
        .buttonStyle(.pressable)
        .foregroundStyle(theme.accentText)
        .disabled(session.isBusy)
        .fixedSize()
    }
}

private struct BranchButton: View {
    let session: DiffSession
    let action: HeadBranch.Action
    let name: String

    var body: some View {
        FilledButton(title: action == .delete ? "Delete branch" : "Restore branch", height: 34) { Task { await session.changeBranch() } }
            .fixedSize()
            .disabled(session.isBusy)
            .help(action == .delete ? "Deletes \(name) on GitHub and leaves your Mac’s copy alone" : "Puts \(name) back on GitHub")
    }
}

/// How much of the stack to merge, and which way.
struct MergeMenu: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let pr: PullRequestDetails

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ClickAway { session.isMergeMenuOpen = false }
            DropPanel(width: AppConfig.Diff.mergeMenuWidth) {
                if session.isStacked {
                    heading("How much")
                    ScrollView { amounts }.scrollIndicators(.never).frame(maxHeight: 250).fixedSize(horizontal: false, vertical: true)
                    heading("How")
                }
                ForEach(pr.methods) { method in
                    DropRow(symbol: method == session.mergeMethod ? "checkmark" : "", title: method.title, lines: [session.isStacked && method == .squash ? "One commit for each PR" : method.blurb]) {
                        session.settings.mergeMethod = method
                        session.isMergeMenuOpen = false
                    }
                }
            }
            .padding(EdgeInsets(top: 0, leading: 0, bottom: 58, trailing: 16))
        }
    }

    private var amounts: some View {
        let open = (session.stack?.layers ?? []).filter { $0.isStacked && $0.state != .merged }
        let picked = session.landing.last?.number
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(open.enumerated().reversed()), id: \.element.id) { index, layer in
                let blocker = open[...index].lazy.compactMap(\.blocker).first
                DropRow(
                    symbol: layer.number == picked ? "checkmark" : "",
                    title: index == open.count - 1 ? "The whole stack" : index == 0 ? "Only #\(layer.number)" : "Up to #\(layer.number)",
                    lines: [blocker ?? (index == 0 ? layer.title : "\(index + 1) PRs, up to \(layer.title)")]
                ) { session.mergeUpTo = layer.number }
                    .disabled(blocker != nil)
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(type.ui(11.5)).foregroundStyle(theme.faint).padding(EdgeInsets(top: 8, leading: 10, bottom: 3, trailing: 10))
    }
}
