import PigeonholeDiff
import SwiftUI

/// Everything inside one diff window.
public struct DiffWindowView: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var session: DiffSession

    public init(session: DiffSession) { self.session = session }

    public var body: some View {
        VStack(spacing: 0) {
            DiffHeader(session: session)
            theme.line.frame(height: 1)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ScopeButton(session: session).padding([.horizontal, .top], 8)
                    if session.isUncommitted { ChangesPanel(session: session) } else { FilesPanel(session: session) }
                }
                .frame(width: AppConfig.Diff.sideWidth)
                theme.line.frame(width: 1)
                DiffPane(session: session)
            }
            .overlay(alignment: .topLeading) {
                if session.overlay == .scope { ScopeMenu(session: session) }
            }
            .overlay(alignment: .topTrailing) {
                if session.isSyncOpen { SyncMenu(session: session) }
                if session.overlay == .reviewers { ReviewersMenu(session: session) }
            }
        }
        .background(theme.window)
        .overlay { sheet }
        .overlay(alignment: .bottom) {
            if let toast = session.toast { ToastView(session: session, toast: toast).padding(.bottom, 28).transition(.lift(reduceMotion: reduceMotion)) }
        }
        .animation(.smooth(duration: AppConfig.Motion.settle), value: session.toast)
        .animation(.easeOut(duration: AppConfig.Motion.quick), value: session.overlay)
        .ignoresSafeArea()
        .onChange(of: theme.id) { session.recolor() }
        .onChange(of: session.overlay) { _, overlay in
            // Leaves the keys with the window once a text box is gone.
            if overlay == nil { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
    }

    @ViewBuilder private var sheet: some View {
        switch session.overlay {
        case .goTo, .shortcuts: GoToView(session: session)
        case .stashes: StashSheet(session: session)
        case .pullRequest: PullRequestSheet(session: session)
        case .review: ReviewSheet(session: session)
        case .scope, .reviewers, nil: EmptyView()
        }
    }
}

private struct ToastView: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let toast: DiffToast

    var body: some View {
        HStack(spacing: 14) {
            Text(toast.text)
                .lineLimit(toast.isError ? 8 : 1)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if toast.canUndo {
                Button("Undo") { session.undoLast() }.buttonStyle(.plain).underline().opacity(0.8)
            }
            if toast.isError {
                Button { session.toast = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.plain).opacity(0.7).accessibilityLabel("Close")
            }
        }
        .font(type.ui(13, .medium))
        .foregroundStyle(theme.window)
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.text).shadow(color: .black.opacity(0.3), radius: 12, y: 8))
        .frame(maxWidth: 560)
        .accessibilityElement(children: .contain)
    }
}

/// Where a PR goes, after the branch it comes from.
struct MergeTarget: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let base: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.faint)
            Text(base)
                .font(type.ui(12, .semibold))
                .foregroundStyle(theme.accentSoftText)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(theme.accentSoft))
        }
        .help("Merges into \(base)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Merges into \(base)")
    }
}

struct DiffHeader: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 0) {
                QuietButton(help: "Go to another branch (\(session.settings.key(for: .goTo)))", shrinks: true, action: { session.perform(.goTo) }) {
                    Text(session.branch).foregroundStyle(theme.text).fontWeight(.semibold).truncationMode(.middle).layoutPriority(1)
                    if let base = session.mergesInto { MergeTarget(base: base).layoutPriority(1) }
                    Text(session.target.repoLabel).fontWeight(.regular).foregroundStyle(theme.faint).truncationMode(.middle).frame(minWidth: 44)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(theme.faint)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, AppConfig.Diff.trafficLights - 14)
            .frame(maxWidth: .infinity)
            HStack(spacing: 4) {
                if session.isBusy { ProgressView().controlSize(.small).padding(.trailing, 6) }
                if session.target.isEditable {
                    QuietButton(help: "Stashes (\(session.settings.key(for: .stashes)))", isOn: session.overlay == .stashes, action: { session.perform(.stashes) }) {
                        Image(systemName: "tray").font(.system(size: 12, weight: .medium))
                        if !session.stashes.isEmpty { Text("\(session.stashes.count)").monospacedDigit() }
                    }
                    QuietButton(help: "Pull and push (\(session.settings.key(for: .sync)))", isOn: session.isSyncOpen, action: { session.perform(.sync) }) {
                        Text("Sync")
                        if !session.sync.incoming.isEmpty { count("arrow.down", session.sync.incoming.count) }
                        if !session.sync.outgoing.isEmpty { count("arrow.up", session.sync.outgoing.count) }
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(theme.faint)
                    }
                }
                if session.canReview {
                    QuietButton(help: "Review this PR (\(session.settings.key(for: .review)))", isOn: session.overlay == .review, action: { session.perform(.review) }) {
                        Image(systemName: "checkmark.bubble").font(.system(size: 12, weight: .medium))
                        Text("Review")
                    }
                }
                if session.canAskReviewers {
                    QuietButton(help: "Add reviewers (\(session.settings.key(for: .reviewers)))", isOn: session.overlay == .reviewers, action: { session.perform(.reviewers) }) {
                        Image(systemName: "person.badge.plus").font(.system(size: 12, weight: .medium))
                        Text("Add reviewers")
                    }
                }
                if session.pullRequest != nil {
                    QuietButton(help: "Comments and merge (\(session.settings.key(for: .pullRequest)))", isOn: session.overlay == .pullRequest, action: { session.perform(.pullRequest) }) {
                        if let place = session.stackPosition {
                            Image(systemName: "square.3.layers.3d").font(.system(size: 12, weight: .medium))
                            Text("\(place.index) of \(place.count)").monospacedDigit().padding(.trailing, 4)
                        }
                        Image(systemName: "bubble.left").font(.system(size: 12, weight: .medium))
                        let open = session.details?.unresolvedCount ?? session.pullRequest?.unresolvedThreads ?? 0
                        Text(open > 0 ? "\(open)" : "PR").monospacedDigit()
                    }
                }
                if session.canMarkReady { ReadyButton(session: session, height: 28).padding(.leading, 6) }
            }
            // Leaves the rest for two branch names, which can both be long.
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 12)
        .frame(height: AppConfig.Diff.headerHeight)
        .background(TitleBar { session.perform(.fullScreen) })
    }

    private func count(_ symbol: String, _ value: Int) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
            Text("\(value)").monospacedDigit()
        }
    }
}

/// Pull and push, each listing exactly what would move.
private struct SyncMenu: View {
    @Environment(\.theme) private var theme
    let session: DiffSession

    var body: some View {
        let (incoming, outgoing) = (session.sync.incoming, session.sync.outgoing)
        ZStack(alignment: .topTrailing) {
            ClickAway { session.isSyncOpen = false }
            DropPanel(width: 290) {
                DropRow(symbol: "arrow.down", title: incoming.isEmpty ? "Nothing to pull" : "Pull \(plural(incoming.count, "commit"))",
                        lines: list(incoming), hint: session.settings.key(for: .pull)) { session.pull() }
                    .disabled(incoming.isEmpty || session.isBusy)
                DropRow(symbol: "arrow.up", title: pushTitle, lines: list(outgoing), hint: session.settings.key(for: .push)) { session.push() }
                    .disabled((outgoing.isEmpty && session.sync.isPublished) || session.isBusy)
                if !incoming.isEmpty, !outgoing.isEmpty {
                    DropRow(symbol: "arrow.up.arrow.down", title: "Pull, then push") { session.pullThenPush() }.disabled(session.isBusy)
                }
                theme.line.frame(height: 1).padding(.horizontal, 10).padding(.vertical, 5)
                DropRow(symbol: "arrow.clockwise", title: session.isFetching ? "Checking…" : "Check for updates") {
                    Task { await session.checkForUpdates(quietly: false) }
                }
                .disabled(session.isFetching)
            }
            .padding(.trailing, 14)
            .padding(.top, 2)
        }
    }

    private var pushTitle: String {
        if !session.sync.isPublished { return "Push this new branch" }
        return session.sync.outgoing.isEmpty ? "Nothing to push" : "Push \(plural(session.sync.outgoing.count, "commit"))"
    }

    private func list(_ commits: [Commit]) -> [String] {
        commits.count <= 4 ? commits.map(\.subject) : commits.prefix(3).map(\.subject) + ["and \(commits.count - 3) more"]
    }
}
