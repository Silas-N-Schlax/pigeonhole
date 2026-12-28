import PigeonholeDiff
import SwiftUI

/// One person's words.
struct SayView: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let comment: Comment
    var continues = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(person: comment.author, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(comment.author.login).font(type.ui(13, .semibold)).foregroundStyle(theme.text)
                    Text(Age.short(from: comment.date, to: .now)).font(type.ui(13)).foregroundStyle(theme.faint)
                }
                .frame(minHeight: 20)
                MarkdownText(comment.body, images: comment.images, size: 13.5)
            }
        }
        .padding(.bottom, continues ? 16 : 0)
        .background(alignment: .topLeading) {
            if continues { theme.line.frame(width: 1).padding(EdgeInsets(top: 34, leading: 13.5, bottom: 5, trailing: 0)) }
        }
    }
}

/// A review or a comment, with whatever was said on the code hung under it.
struct ConversationItemView: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let item: ConversationItem

    private var hasHead: Bool { item.review != nil || item.words != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let author = item.review?.author ?? item.words?.author { head(author) }
            ForEach(item.threads) { thread in
                ThreadView(session: session, thread: thread).padding(.leading, hasHead ? 40 : 0).id("thread \(thread.id)")
            }
        }
        // Runs down from the face, so it's plain what belongs to whom.
        .background(alignment: .topLeading) {
            if hasHead, !item.threads.isEmpty { theme.line.frame(width: 1).padding(EdgeInsets(top: 34, leading: 13.5, bottom: 0, trailing: 0)) }
        }
        .padding(.bottom, 26)
    }

    private func head(_ author: Person) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(person: author, size: 28)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(author.login).font(type.ui(13, .semibold)).foregroundStyle(theme.text)
                    if let review = item.review { VerdictLabel(verdict: review.verdict) }
                    Text(Age.short(from: item.date, to: .now)).font(type.ui(13)).foregroundStyle(theme.faint).padding(.leading, 2)
                }
                .frame(minHeight: 28)
                if let words = item.words { MarkdownText(words.body, images: words.images, size: 13.5) }
            }
        }
    }
}

private struct VerdictLabel: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let verdict: PullRequestReview.Verdict

    var body: some View {
        let (label, symbol, color): (String, String?, Color) = switch verdict {
        case .approved: ("approved", "checkmark.circle.fill", theme.added)
        case .changesRequested: ("asked for changes", "exclamationmark.circle.fill", theme.removed)
        case .commented: ("reviewed", nil, theme.dim)
        case .dismissed: ("reviewed, since dismissed", nil, theme.faint)
        }
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
            Text(label).font(type.ui(13))
        }
        .foregroundStyle(color)
    }
}

/// One conversation on a card of its own, under the code it's about.
struct ThreadView: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let thread: CommentThread

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let path = thread.path { place(path) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(thread.comments.enumerated()), id: \.element.id) { index, comment in
                    SayView(comment: comment, continues: thread.canReply || index < thread.comments.count - 1)
                }
                if thread.canReply {
                    ReplyBox(session: session, key: thread.id, prompt: "Reply", verb: "Reply") { try await $0.reply(to: thread.id, body: $1) }
                }
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .card(radius: 12)
    }

    private func place(_ path: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { session.showInDiff(thread) } label: {
                    HStack(spacing: 8) {
                        Text(FilePath.name(path)).font(type.ui(12.5, .semibold)).foregroundStyle(theme.text).layoutPriority(1)
                        Text(FilePath.folder(path)).font(type.ui(12.5)).foregroundStyle(theme.faint).truncationMode(.head)
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show \(path)")
                // The code has changed since, so there's no line to point at.
                if thread.line == nil, !thread.excerpt.isEmpty { tag("Outdated") }
                if thread.isResolved { tag("Resolved") } else if thread.canResolve {
                    QuietButton(help: "Mark this as sorted out", action: { Task { await session.resolve(thread) } }) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                        Text("Resolve")
                    }
                    .padding(.trailing, -8)
                    .disabled(session.isBusy)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(theme.slot)
            theme.line.frame(height: 1)
            if !thread.excerpt.isEmpty {
                Button { session.showInDiff(thread) } label: { ExcerptView(lines: thread.excerpt, path: path).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .help("Show \(path)")
                theme.line.frame(height: 1)
            }
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(type.ui(11.5, .medium)).foregroundStyle(theme.dim).padding(.horizontal, 8).frame(height: 20)
            .background(Capsule().fill(theme.seg)).fixedSize()
    }
}

/// The few lines of code a comment is about, colored like the diff.
private struct ExcerptView: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var runs: [[StyleRun]]?
    let lines: [ExcerptLine]
    let path: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(spacing: 0) {
                    Text(String(line.number)).font(type.ui(11)).monospacedDigit().foregroundStyle(theme.faint).frame(width: 44, alignment: .trailing)
                    Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : "")
                        .foregroundStyle(line.kind == .added ? theme.added : theme.removed).frame(width: 24)
                    Text(colored(index)).lineLimit(1)
                    Spacer(minLength: 12)
                }
                .font(type.mono(12))
                .frame(height: 21)
                .background(fill(line.kind))
            }
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(theme.id) \(path) \(lines.map(\.text))") {
            runs = await SyntaxHighlighter.shared.styles(for: lines.map(\.text), path: path, isDark: theme.isDark)
        }
    }

    private func fill(_ kind: DiffCell.Kind) -> Color {
        switch kind {
        case .added: theme.good.opacity(0.13)
        case .removed: theme.tag(0).dot.opacity(0.13)
        case .context: .clear
        }
    }

    /// Code from deep inside a file starts at the left here.
    private var indent: Int {
        lines.filter { !$0.text.allSatisfy(\.isWhitespace) }.map { $0.text.prefix { $0 == " " || $0 == "\t" }.utf16.count }.min() ?? 0
    }

    private func colored(_ index: Int) -> AttributedString {
        let text = NSMutableAttributedString(string: lines[index].text)
        if let runs, runs.indices.contains(index) {
            var place = 0
            for run in runs[index] where place + run.length <= text.length {
                text.addAttribute(.foregroundColor, value: NSColor(hex: run.style.color), range: NSRange(location: place, length: run.length))
                place += run.length
            }
        }
        text.deleteCharacters(in: NSRange(location: 0, length: min(indent, text.length)))
        return (try? AttributedString(text, including: \.appKit)) ?? AttributedString(text.string)
    }
}

/// A pill until you click it, then a box with the formatting buttons.
struct ReplyBox: View {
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
            Avatar(person: session.viewer, size: 28)
            if session.replyingTo == key { box } else {
                Button { session.replyingTo = key } label: {
                    Text(draft.isEmpty ? prompt : draft)
                        .font(type.ui(13))
                        .foregroundStyle(draft.isEmpty ? theme.faint : theme.dim)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(theme.ringStrong))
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
