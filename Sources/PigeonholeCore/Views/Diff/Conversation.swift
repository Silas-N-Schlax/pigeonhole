import PigeonholeDiff
import SwiftUI

/// One person's words.
struct SayView<Trailing: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let comment: Comment
    var continues = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(person: comment.author, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(comment.author.login).font(type.ui(13, .semibold)).foregroundStyle(theme.text)
                    Text(Age.short(from: comment.date, to: .now)).font(type.ui(13)).foregroundStyle(theme.faint)
                    Spacer(minLength: 0)
                    trailing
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

extension SayView where Trailing == EmptyView {
    init(comment: Comment, continues: Bool = false) { self.init(comment: comment, continues: continues) { EmptyView() } }
}

/// One conversation on a card of its own, under the line it's about.
struct ThreadView: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let thread: CommentThread

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let path = thread.path { line(path) }
            VStack(alignment: .leading, spacing: 0) {
                let canReply = thread.canReply && thread.path != nil
                ForEach(Array(thread.comments.enumerated()), id: \.element.id) { index, comment in
                    SayView(comment: comment, continues: canReply || index < thread.comments.count - 1) {
                        if index == 0, thread.canResolve, !thread.isResolved {
                            QuietButton(help: "Mark this as sorted out", action: { Task { await session.resolve(thread) } }) {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                                Text("Resolve")
                            }
                            .padding(.trailing, -6)
                            .disabled(session.isBusy)
                        }
                    }
                }
                if canReply {
                    ReplyBox(session: session, key: thread.id, prompt: "Reply", verb: "Reply") { try await $0.reply(to: thread.id, body: $1) }
                }
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .card(radius: 12)
        .padding(.bottom, 12)
    }

    private func line(_ path: String) -> some View {
        Button { session.showInDiff(thread) } label: {
            HStack(spacing: 10) {
                Text(thread.snippet ?? "").font(type.mono(12)).foregroundStyle(theme.text)
                Spacer(minLength: 0)
                Text(FilePath.name(path)).font(type.ui(12)).foregroundStyle(theme.faint).layoutPriority(1)
            }
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(theme.slot)
            .overlay(alignment: .bottom) { theme.line.frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show \(path)")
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
