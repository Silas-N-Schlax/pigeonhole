import PigeonholeDiff
import SwiftUI

/// The PR: what it says, what people said back, and merging. Its stack, if
/// it's in one, runs down the side.
struct PullRequestSheet: View {
    @Environment(\.theme) private var theme
    let session: DiffSession

    var body: some View {
        let hasStack = session.isStacked || session.stack?.number != nil
        SheetScrim(close: { session.overlay = nil }) {
            HStack(spacing: 0) {
                if hasStack, let stack = session.stack {
                    StackRail(session: session, stack: stack).frame(width: AppConfig.Diff.stackWidth)
                    theme.line.frame(width: 1)
                }
                Group {
                    if let pr = session.details { PullRequestPage(session: session, pr: pr) } else if let error = session.detailsError {
                        LoadFailure(text: error, retry: session.retry).frame(maxHeight: hasStack ? .infinity : 220)
                    } else {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: hasStack ? .infinity : 220)
                    }
                }
                .frame(maxWidth: AppConfig.Diff.pullRequestWidth)
            }
            // Holds still as you go from one PR in the stack to the next.
            .frame(minHeight: hasStack ? 0 : nil, maxHeight: AppConfig.Diff.pullRequestHeight)
            .fixedSize(horizontal: false, vertical: !hasStack && session.details == nil)
        }
    }
}

private struct PullRequestPage: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var showsResolved = false
    let session: DiffSession
    let pr: PullRequestDetails

    var body: some View {
        VStack(spacing: 0) {
            PullRequestHeading(session: session, pr: pr)
            theme.line.frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let stack = session.stack, !stack.loose.isEmpty { StackOffer(session: session, stack: stack).padding(.bottom, 22) }
                        description
                        conversation
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                }
                .onAppear {
                    guard let id = session.focusedThread else { return }
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: .top) }
                }
            }
            MergeFooter(session: session, pr: pr)
        }
        .overlay(alignment: .bottomTrailing) { if session.isMergeMenuOpen { MergeMenu(session: session, pr: pr) } }
    }

    private var description: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Avatar(person: pr.author, size: 28)
                Text(pr.author.login).font(type.ui(13, .semibold)).foregroundStyle(theme.text)
                Text(Age.short(from: pr.createdAt, to: .now)).font(type.ui(13)).foregroundStyle(theme.faint)
            }
            if pr.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No description").font(type.ui(14)).foregroundStyle(theme.faint)
            } else {
                MarkdownText(pr.body, images: pr.images, size: 14).frame(maxWidth: AppConfig.Diff.proseWidth, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var conversation: some View {
        HStack(spacing: 7) {
            Text("Comments").font(type.ui(14, .semibold)).foregroundStyle(theme.text)
            if !pr.openThreads.isEmpty { Text("\(pr.openThreads.count)").font(type.ui(13)).foregroundStyle(theme.faint).monospacedDigit() }
            Spacer()
            if !pr.resolvedThreads.isEmpty {
                QuietButton(action: { showsResolved.toggle() }) { Text("\(showsResolved ? "Hide" : "Show") \(pr.resolvedThreads.count) resolved") }
                    .padding(.trailing, -9)
            }
        }
        .frame(height: 28)
        .padding(.top, 30)
        .padding(.bottom, 10)
        ForEach(pr.openThreads) { ThreadView(session: session, thread: $0).id($0.id) }
        if showsResolved { ForEach(pr.resolvedThreads) { ThreadView(session: session, thread: $0).id($0.id) } }
        if pr.state == .open {
            ReplyBox(session: session, key: pr.id, prompt: "Add a comment", verb: "Comment") { try await $0.comment(on: pr.id, body: $1) }
                .padding(.top, 4)
        }
    }
}

private struct PullRequestHeading: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let pr: PullRequestDetails

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 4) {
                Text(pr.title.withoutTicks).font(type.ui(20, .semibold)).foregroundStyle(theme.text).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 12)
                HStack(spacing: 8) { ForEach(pr.reviewers.prefix(5), id: \.self) { ReviewerView(reviewer: $0) } }.padding(.trailing, 8)
                SmallButton(symbol: "arrow.up.right.square", help: "Open on GitHub") { session.openOnGitHub() }
                SmallButton(symbol: "xmark", help: "Close (esc)") { session.overlay = nil }
            }
            FlowLayout(spacing: 12) {
                StandingChip(standing: standing)
                Text("#\(String(pr.number))").monospacedDigit().frame(height: 22)
                HStack(spacing: 6) {
                    Text(pr.head).truncationMode(.middle)
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.faint)
                    Text(pr.base).truncationMode(.middle)
                }
                .font(type.mono(11.5))
                .foregroundStyle(theme.dim)
                .frame(maxWidth: 320)
                .frame(height: 22)
                .help("\(pr.head) goes into \(pr.base)")
                // The chip already says so.
                if pr.checks != .none, standing != .failing, standing != .running {
                    HStack(spacing: 6) {
                        Dot(color: theme.dot(pr.checks))
                        Text(pr.checks == .passing ? "CI passing" : pr.checks == .running ? "CI running" : "CI failing")
                    }
                    .frame(height: 22)
                }
                LineCounts(additions: pr.additions, deletions: pr.deletions).frame(height: 22)
            }
            .font(type.ui(12.5))
            .foregroundStyle(theme.faint)
            .lineLimit(1)
        }
        .padding(EdgeInsets(top: 20, leading: 28, bottom: 16, trailing: 16))
    }

    private var standing: StackLayer.Standing {
        StackLayer(
            id: pr.id, number: pr.number, title: pr.title, url: pr.url, author: pr.author.login, branch: pr.head, base: pr.base,
            headCommit: pr.headCommit, state: pr.state, isDraft: pr.isDraft, mergeable: pr.mergeable, mergeState: pr.mergeState,
            reviewDecision: pr.reviewDecision, checks: pr.checks
        ).standing
    }
}

private struct StandingChip: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let standing: StackLayer.Standing

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: standing.symbol).font(.system(size: 9, weight: .bold))
            Text(standing.label).font(type.ui(11.5, .semibold))
        }
        .foregroundStyle(theme.tag(standing.slot).text)
        .padding(.horizontal, 9)
        .frame(height: 22)
        .background(Capsule().fill(theme.tag(standing.slot).fill))
    }
}

private struct ReviewerView: View {
    @Environment(\.theme) private var theme
    let reviewer: Reviewer

    var body: some View {
        let (color, symbol, label): (Color, String?, String) = switch reviewer.verdict {
        case .approved: (theme.good, "checkmark", "approved")
        case .changesRequested: (theme.tag(0).dot, "minus", "asked for changes")
        case .waiting: (theme.tag(5).dot, nil, "hasn’t reviewed yet")
        }
        Avatar(person: reviewer.person, size: 24)
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(color).frame(width: 11, height: 11)
                    .overlay { if let symbol { Image(systemName: symbol).font(.system(size: 6, weight: .heavy)).foregroundStyle(theme.window) } }
                    .background(Circle().fill(theme.window).padding(-2))
                    .offset(x: 3, y: 3)
            }
            .help("\(reviewer.person.login) \(label)")
    }
}
