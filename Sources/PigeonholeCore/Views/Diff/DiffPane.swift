import PigeonholeDiff
import SwiftUI

/// The code, under a line saying whose it is.
struct DiffPane: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession

    var body: some View {
        VStack(spacing: 0) {
            if session.tab == .changes { fileTitle } else { historyTitle }
            if session.pane.rows.isEmpty { empty } else {
                CodeView(content: content, reveal: session.pane.reveal, actions: actions)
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
        if session.tab == .changes {
            content.side = session.file?.side
        } else if session.pick == .everything {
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
                if wasFar || session.tab == .changes { session.pane.show(.change(change)) }
            },
            toggle: { session.toggle($0) },
            discard: { session.discard($0) },
            openFold: { session.open(fold: $0) },
            openThread: { session.openThread($0) }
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

    @ViewBuilder private var historyTitle: some View {
        if !session.history.isEmpty {
            HStack(spacing: 12) {
                if let commit = session.pickedCommit {
                    Avatar(person: session.details?.commitAuthors[commit.id] ?? Person(login: commit.author))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(commit.subject).font(type.ui(13.5, .semibold)).foregroundStyle(theme.text)
                        Text("\(commit.author) · \(Age.short(from: commit.date, to: .now)) · ").font(type.ui(13)).foregroundStyle(theme.faint)
                            + Text(commit.shortID).font(type.mono(12)).foregroundStyle(theme.faint)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.details?.title ?? session.pullRequest?.title ?? session.branch).font(type.ui(13.5, .semibold)).foregroundStyle(theme.text)
                        Text("\(plural(session.pane.files.count, "file")) changed").font(type.ui(13)).foregroundStyle(theme.faint)
                    }
                }
                Spacer(minLength: 12)
                ViewButtons(session: session)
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
            } else if session.tab == .changes, session.status?.isClean == true {
                Text("Nothing to commit").font(type.ui(14, .semibold)).foregroundStyle(theme.text)
                Text("Edits show up here as you save them")
            } else if session.tab == .history, session.history.isEmpty {
                Text("No commits yet").font(type.ui(14, .semibold)).foregroundStyle(theme.text)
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
