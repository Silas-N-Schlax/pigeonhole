import PigeonholeDiff
import SwiftUI

/// The code, under a line saying whose it is.
struct DiffPane: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession

    var body: some View {
        VStack(spacing: 0) {
            if session.isUncommitted { fileTitle } else { scopeTitle }
            if session.pane.rows.isEmpty { empty } else {
                CodeView(content: content, reveal: session.pane.reveal, actions: actions, reader: session.reader)
                    .overlay(alignment: .topTrailing) { if session.find != nil { FindBar(session: session) } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { session.details?.threads.compactMap(\.comments.first?.author).forEach(AvatarStore.shared.load) }
        .onChange(of: session.details) { _, details in
            details?.threads.compactMap(\.comments.first?.author).forEach(AvatarStore.shared.load)
        }
    }

    private var content: CodeContent {
        var content = CodeContent()
        let pane = session.pane
        content.key = pane.key
        content.version = pane.version
        content.files = pane.files
        content.rows = pane.rows
        content.styles = pane.styles
        content.current = pane.current
        content.fresh = pane.fresh
        content.freshAt = pane.freshAt
        content.wraps = session.settings.wraps
        content.codeSize = session.settings.codeSize
        content.find = session.find?.query ?? ""
        content.match = session.find?.current
        if session.isUncommitted {
            content.side = session.file?.side
        } else {
            content.pins = (session.details?.openThreads ?? []).compactMap { thread in
                guard let path = thread.path, let line = session.line(of: thread), let first = thread.comments.first else { return nil }
                return CommentPin(id: thread.id, path: path, line: line, isOnOldSide: thread.isOnOldSide, author: first.author, count: thread.comments.count)
            }
            content.avatars = AvatarStore.shared.images
        }
        return content
    }

    private var actions: CodeActions {
        CodeActions(
            select: { change in
                let wasFar = session.pane.current?.file != change.file
                session.pane.current = change
                if wasFar || session.isUncommitted { session.pane.show(.change(change)) }
            },
            toggle: { session.toggle($0) },
            discard: { session.discard($0) },
            openFold: { session.open(fold: $0) },
            openThread: { session.openThread($0) },
            reached: { session.reached(file: $0) }
        )
    }

    @ViewBuilder private var fileTitle: some View {
        if let file = session.file {
            HStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(file.name).font(type.ui(13, .semibold)).foregroundStyle(theme.text)
                    Text(file.folder).font(type.ui(13)).foregroundStyle(theme.faint).truncationMode(.head)
                }
                .lineLimit(1)
                Spacer(minLength: 12)
                LineCounts(additions: session.pane.additions, deletions: session.pane.deletions).padding(.trailing, 6)
                ViewButtons(session: session)
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .frame(height: 42)
        }
    }

    @ViewBuilder private var scopeTitle: some View {
        if !session.history.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                if let commit = session.pickedCommit {
                    Avatar(person: session.details?.commitAuthors[commit.id] ?? Person(login: commit.author))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(commit.subject).font(type.ui(13.5, .semibold)).foregroundStyle(theme.text)
                        Text("\(commit.author) · \(Age.short(from: commit.date, to: .now)) · ").font(type.ui(13)).foregroundStyle(theme.faint)
                            + Text(commit.shortID).font(type.mono(12)).foregroundStyle(theme.faint)
                        if !commit.body.isEmpty {
                            Text(commit.body).font(type.ui(13)).foregroundStyle(theme.dim).lineLimit(5).textSelection(.enabled).help(commit.body).padding(.top, 5)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.details?.title ?? session.pullRequest?.title ?? session.branch).font(type.ui(13.5, .semibold)).foregroundStyle(theme.text)
                        Text("\(plural(session.pane.files.count, "file")) changed").font(type.ui(13)).foregroundStyle(theme.faint)
                    }
                }
                Spacer(minLength: 12)
                HStack(spacing: 4) {
                    if let commit = session.pickedCommit { CommitSteps(session: session, commit: commit) }
                    ViewButtons(session: session)
                }
            }
            .lineLimit(1)
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .padding(.top, 14)
            .padding(.bottom, 4)
        }
    }

    @ViewBuilder private var empty: some View {
        VStack(spacing: 4) {
            if !session.hasLoaded || session.pane.isLoading {
                ProgressView().controlSize(.small)
            } else if let error = session.pane.failure ?? (session.history.isEmpty ? session.detailsError : nil) {
                LoadFailure(text: error, retry: session.retry)
            } else if session.isUncommitted, session.status?.isClean == true {
                Text("Nothing to commit").font(type.ui(14, .semibold)).foregroundStyle(theme.text)
                Text("Edits show up here as you save them")
                if !session.ownCommits.isEmpty {
                    FilledButton(title: session.pullRequest == nil ? "See the entire branch" : "See the entire PR") { session.look(at: .everything) }
                        .padding(.top, 12)
                }
            } else if !session.isUncommitted, session.history.isEmpty {
                Text("No commits yet").font(type.ui(14, .semibold)).foregroundStyle(theme.text)
            } else if session.scope == .everything, session.isEmptyBranch {
                Text("Nothing on this branch yet").font(type.ui(14, .semibold)).foregroundStyle(theme.text)
                Text("Commits show up here as you make them")
            } else if !session.pane.key.isEmpty {
                Text("No files changed").font(type.ui(14, .semibold)).foregroundStyle(theme.text)
            }
        }
        .font(type.ui(13))
        .foregroundStyle(theme.faint)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Something didn't load, and what to do about it.
struct LoadFailure: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let text: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text(text).font(type.ui(13)).foregroundStyle(theme.dim).multilineTextAlignment(.center)
            FilledButton(title: "Try again", action: retry)
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity)
    }
}

/// Reading a PR one commit at a time.
private struct CommitSteps: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession
    let commit: Commit

    var body: some View {
        SmallButton(symbol: "chevron.left", help: "Older commit (\(session.settings.key(for: .olderCommit)))") { session.step(newer: false) }
            .disabled(session.history.last?.id == commit.id)
        if let (index, count) = session.position(of: commit) {
            Text("\(index) of \(count)").font(type.ui(12)).monospacedDigit().foregroundStyle(theme.faint)
        }
        SmallButton(symbol: "chevron.right", help: "Newer commit (\(session.settings.key(for: .newerCommit)))") { session.step(newer: true) }
            .disabled(session.history.first?.id == commit.id)
    }
}

private struct ViewButtons: View {
    let session: DiffSession

    var body: some View {
        let settings = session.settings
        QuietButton(help: "Whole file or only changes (\(settings.key(for: .wholeFile)))", action: { session.perform(.wholeFile) }) {
            Text(settings.showsWholeFile ? "Show only changes" : "Show whole file")
        }
        SmallButton(symbol: "rectangle.split.2x1", help: "Side by side (\(settings.key(for: .sideBySide)))", isOn: settings.isSplit) { session.perform(.sideBySide) }
    }
}
