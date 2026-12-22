import PigeonholeDiff
import SwiftUI

/// Comments and merging, out of the way until you ask for them.
struct PullRequestSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var showsResolved = false
    let session: DiffSession

    var body: some View {
        SheetScrim(close: { session.overlay = nil }) {
            Group {
                if let pr = session.details { sheet(pr) } else if let error = session.detailsError {
                    LoadFailure(text: error, retry: session.retry).frame(height: 220)
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: 220)
                }
            }
            .frame(width: AppConfig.Diff.pullRequestWidth)
        }
    }

    private func sheet(_ pr: PullRequestDetails) -> some View {
        VStack(spacing: 0) {
            title(pr)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !pr.body.isEmpty {
                            SayView(comment: Comment(id: pr.id, author: pr.author, body: pr.body, date: pr.createdAt)).padding(.bottom, 18)
                        }
                        ForEach(pr.openThreads) { ThreadView(session: session, thread: $0).id($0.id) }
                        if !pr.resolvedThreads.isEmpty {
                            rule
                            QuietButton(action: { showsResolved.toggle() }) {
                                Text("\(showsResolved ? "Hide" : "Show") \(plural(pr.resolvedThreads.count, "resolved comment"))")
                            }
                            .padding(.leading, -9)
                            .padding(.vertical, 8)
                            if showsResolved { ForEach(pr.resolvedThreads) { ThreadView(session: session, thread: $0).id($0.id) } }
                        }
                        if pr.state == .open {
                            rule
                            ReplyBox(session: session, key: pr.id, prompt: "Add a comment", verb: "Comment") { try await $0.comment(on: pr.id, body: $1) }
                                .padding(.vertical, 18)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 4)
                }
                .frame(maxHeight: 640)
                .fixedSize(horizontal: false, vertical: true)
                .onAppear {
                    guard let id = session.focusedThread else { return }
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: .top) }
                }
            }
            .layoutPriority(-1)
            MergeFooter(session: session, pr: pr)
        }
    }

    private var rule: some View { theme.line.frame(height: 1) }

    private func title(_ pr: PullRequestDetails) -> some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                Text(pr.title).font(type.ui(16, .semibold)).foregroundStyle(theme.text).lineLimit(2)
                HStack(spacing: 7) {
                    Text("\(session.pullRequest?.fullRepo ?? session.target.repoLabel) #\(String(pr.number))")
                    if pr.checks != .none {
                        Dot(color: theme.dot(pr.checks))
                        Text(["CI passing", "CI running", "CI failing"][[.passing, .running, .failing].firstIndex(of: pr.checks) ?? 0]).font(type.ui(12))
                    }
                }
                .font(type.ui(13))
                .foregroundStyle(theme.faint)
            }
            Spacer(minLength: 12)
            HStack(spacing: 9) { ForEach(pr.reviewers.prefix(5), id: \.self) { ReviewerView(reviewer: $0) } }.padding(.trailing, 10)
            SmallButton(symbol: "arrow.up.right.square", help: "Open on GitHub") { session.openOnGitHub() }
            SmallButton(symbol: "xmark", help: "Close (esc)") { session.overlay = nil }
        }
        .padding(EdgeInsets(top: 18, leading: 22, bottom: 14, trailing: 16))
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
        Avatar(person: reviewer.person, size: 28)
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(color).frame(width: 13, height: 13)
                    .overlay { if let symbol { Image(systemName: symbol).font(.system(size: 7, weight: .heavy)).foregroundStyle(theme.window) } }
                    .background(Circle().fill(theme.window).padding(-2))
                    .offset(x: 3, y: 3)
            }
            .help("\(reviewer.person.login) \(label)")
    }
}

/// One person's words.
private struct SayView<Trailing: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let comment: Comment
    var continues = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(person: comment.author)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(comment.author.login).font(type.ui(13, .semibold)).foregroundStyle(theme.text)
                    Text(Age.short(from: comment.date, to: .now)).font(type.ui(13)).foregroundStyle(theme.faint)
                    Spacer(minLength: 0)
                    trailing
                }
                .frame(minHeight: 20)
                MarkdownText(comment.body)
            }
        }
        .padding(.bottom, continues ? 16 : 0)
        .background(alignment: .topLeading) {
            if continues { theme.line.frame(width: 1).padding(EdgeInsets(top: 38, leading: 15.5, bottom: 5, trailing: 0)) }
        }
    }
}

private extension SayView where Trailing == EmptyView {
    init(comment: Comment, continues: Bool = false) { self.init(comment: comment, continues: continues) { EmptyView() } }
}

private struct ThreadView: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let thread: CommentThread

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            theme.line.frame(height: 1).padding(.bottom, 18)
            if let path = thread.path {
                Button { session.showInDiff(thread) } label: {
                    HStack(spacing: 10) {
                        Text(thread.snippet ?? "").font(type.mono(11.5)).foregroundStyle(theme.text)
                        Spacer(minLength: 0)
                        Text(FilePath.name(path)).font(type.ui(11.5)).foregroundStyle(theme.faint).layoutPriority(1)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.slot))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(scale: 0.99))
                .help("Show \(path)")
                .padding(.bottom, 14)
            }
            let canReply = thread.canReply && thread.path != nil
            ForEach(Array(thread.comments.enumerated()), id: \.element.id) { index, comment in
                SayView(comment: comment, continues: canReply || index < thread.comments.count - 1) {
                    if index == 0, thread.canResolve, !thread.isResolved {
                        QuietButton(help: "Mark this as sorted out", action: { Task { await session.resolve(thread) } }) {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                            Text("Resolve")
                        }
                        .disabled(session.isBusy)
                    }
                }
            }
            if canReply {
                ReplyBox(session: session, key: thread.id, prompt: "Reply", verb: "Reply") { try await $0.reply(to: thread.id, body: $1) }
            }
        }
        .padding(.bottom, 18)
    }
}

/// A pill until you click it, then a box with the formatting buttons.
private struct ReplyBox: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var editing = TextBoxEditing()
    @State private var isFocused = false
    @State private var focusToken = 0
    let session: DiffSession
    let key: String
    let prompt: String
    let verb: String
    let send: (GitHubClient, String) async throws -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(person: session.viewer)
            if session.replyingTo == key { box } else {
                Button { session.replyingTo = key } label: {
                    Text(draft.isEmpty ? prompt : draft)
                        .font(type.ui(13))
                        .foregroundStyle(draft.isEmpty ? theme.faint : theme.dim)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .circular).strokeBorder(theme.ringStrong))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var draft: String { session.drafts[key] ?? "" }

    private var box: some View {
        VStack(spacing: 8) {
            TextBox(
                text: Binding(get: { draft }, set: { session.drafts[key] = $0 }), isFocused: $isFocused, focusToken: focusToken,
                minimum: 58, editing: editing, submit: submit
            )
            HStack(spacing: 1) {
                ForEach(MarkdownEditing.allCases, id: \.self) { format in
                    SmallButton(symbol: format.symbol, help: format.help) { editing.apply(format) }
                }
                Spacer()
                QuietButton(help: "Keep what you wrote for later (esc)", action: { session.replyingTo = nil }) { Text("Cancel") }
                FilledButton(title: verb, isMain: true, height: 28, action: submit).disabled(isBlank || session.isBusy)
            }
        }
        .modifier(FieldFrame(isFocused: isFocused))
        .onAppear { DispatchQueue.main.async { focusToken += 1 } }
    }

    private var isBlank: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit() {
        guard !isBlank, !session.isBusy else { return }
        let text = draft
        // Busy from this moment, so a double press can't send it twice.
        session.pending += 1
        Task {
            defer { session.pending -= 1 }
            // What you've typed since it left isn't sent yet.
            guard await session.send({ try await send($0, text) }), session.drafts[key] == text else { return }
            session.drafts[key] = nil
            if session.replyingTo == key { session.replyingTo = nil }
        }
    }
}

private struct MergeFooter: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @FocusState private var isNaming: Bool
    @Bindable var session: DiffSession
    let pr: PullRequestDetails

    var body: some View {
        Group {
            if session.isConfirmingMerge, pr.readiness.isReady { confirm } else { summary }
        }
        .padding(EdgeInsets(top: 14, leading: 22, bottom: 14, trailing: 16))
        .overlay(alignment: .top) { theme.line.frame(height: 1) }
        .overlay(alignment: .bottomTrailing) {
            if session.isMergeMenuOpen {
                DropPanel(width: 300) {
                    ForEach(pr.methods) { method in
                        DropRow(symbol: method == session.mergeMethod ? "checkmark" : "circle.dotted", title: method.title, lines: [method.blurb]) {
                            session.settings.mergeMethod = method
                            session.isMergeMenuOpen = false
                        }
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 58, trailing: 16))
            }
        }
    }

    private var summary: some View {
        let ready = pr.readiness
        let isMerged = pr.state == .merged
        let color = ready.isReady ? theme.tag(3) : isMerged ? theme.tag(6) : pr.state == .closed || pr.checks == .failing || pr.reviewDecision == .changesRequested ? theme.tag(0) : theme.tag(2)
        return HStack(spacing: 12) {
            Image(systemName: ready.isReady ? "checkmark" : isMerged ? "arrow.triangle.merge" : "minus")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(color.text)
                .frame(width: 32, height: 32)
                .background(Circle().fill(color.fill))
            VStack(alignment: .leading, spacing: 1) {
                Text(ready.title).font(type.ui(13, .semibold)).foregroundStyle(theme.text)
                Text(ready.reason).font(type.ui(13)).foregroundStyle(theme.faint).lineLimit(2)
            }
            Spacer(minLength: 12)
            if ready.isReady { mergeButton } else if isMerged {
                FilledButton(title: "Done", height: 34) { session.overlay = nil }
            } else if session.canMarkReady { ReadyButton(session: session, height: 34) }
        }
    }

    private var mergeButton: some View {
        HStack(spacing: 1) {
            Button { session.startMerge() } label: {
                Text(session.mergeMethod.title).font(type.ui(13, .semibold)).padding(.horizontal, 15).frame(height: 34)
                    .background(UnevenRoundedRectangle(topLeadingRadius: 9, bottomLeadingRadius: 9, style: .continuous).fill(theme.accent))
                    .contentShape(Rectangle())
            }
            if pr.methods.count > 1 {
                Button { session.isMergeMenuOpen.toggle() } label: {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).padding(.horizontal, 10).frame(height: 34)
                        .background(UnevenRoundedRectangle(bottomTrailingRadius: 9, topTrailingRadius: 9, style: .continuous).fill(theme.accent))
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Other ways to merge")
            }
        }
        .buttonStyle(.pressable)
        .foregroundStyle(theme.accentText)
        .disabled(session.isBusy)
        .fixedSize()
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
                FilledButton(title: method.title, isMain: true, action: merge).disabled(session.isBusy)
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
}
