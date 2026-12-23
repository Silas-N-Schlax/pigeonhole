import PigeonholeDiff
import SwiftUI

/// What's staged, what isn't, and the box to commit it from.
struct ChangesPanel: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !session.staged.isEmpty {
                            title("Staged", session.staged.count) {
                                SmallButton(symbol: "minus", help: "Unstage everything") { session.unstageAll() }
                            }
                            ForEach(session.staged) { FileRow(session: session, file: $0) }
                            Color.clear.frame(height: 8)
                        }
                        if !session.work.isEmpty {
                            title("Changes", session.work.count) {
                                SmallButton(symbol: "arrow.uturn.backward", help: "Discard everything here", isDanger: true) { session.discard(session.work) }
                                SmallButton(symbol: "plus", help: "Stage everything (\(session.settings.key(for: .stageAll)))") { session.stageAll() }
                            }
                            ForEach(session.work) { FileRow(session: session, file: $0) }
                        }
                    }
                    .padding(8)
                }
                .scrollIndicators(.never)
                .onChange(of: session.selectedFile) { _, id in if let id { proxy.scrollTo(id) } }
            }
            if session.canCommit { CommitBox(session: session) }
        }
    }

    private func title(_ text: String, _ count: Int, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(spacing: 2) {
            (Text(text).fontWeight(.semibold) + Text("  \(count)").foregroundColor(theme.faint))
                .font(type.ui(12))
                .monospacedDigit()
                .foregroundStyle(theme.dim)
            Spacer(minLength: 0)
            buttons()
        }
        .padding(.leading, 8)
        .padding(.trailing, 5)
        .frame(height: AppConfig.Diff.fileRowHeight)
    }
}

extension FileStatus {
    func color(_ theme: Theme) -> Color {
        switch self {
        case .added: theme.tag(3).text
        case .modified: theme.tag(2).text
        case .deleted, .conflicted: theme.tag(0).text
        case .renamed: theme.tag(5).text
        }
    }

    var label: String {
        switch self {
        case .added: "Added"
        case .modified: "Modified"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        case .conflicted: "Conflicted"
        }
    }
}

struct FileRow: View {
    @State private var hovering = false
    let session: DiffSession
    let file: ChangedFile

    var body: some View {
        let on = file.id == session.selectedFile
        HStack(spacing: 2) {
            Button { session.select(file) } label: {
                FileLabel(path: file.path, status: file.status, isOn: on)
            }
            .buttonStyle(.plain)
            if hovering || on {
                if file.status != .deleted { SmallButton(symbol: "doc", help: "Open in your editor") { session.openInEditor(file) } }
                if file.side == .work {
                    SmallButton(symbol: "arrow.uturn.backward", help: "Discard changes", isDanger: true) { session.discard([file]) }
                    SmallButton(symbol: "plus", help: "Stage") { session.toggle(file) }
                } else {
                    SmallButton(symbol: "minus", help: "Unstage") { session.toggle(file) }
                }
            }
            StatusLetter(status: file.status)
        }
        .modifier(FileRowFrame(isOn: on, isHovering: hovering))
        .onHover { hovering = $0 }
        .help(file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
        .contextMenu {
            Button(file.side == .staged ? "Unstage" : "Stage") { session.toggle(file) }
            if file.status != .deleted { Button("Open in editor") { session.openInEditor(file) } }
            if let url = session.path(of: file) { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
            Button("Copy path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(file.path, forType: .string)
            }
            if file.side == .work {
                Divider()
                Button("Discard changes") { session.discard([file]) }
            }
        }
    }
}

/// Every file in the PR or commit you're looking at. They're all on the
/// page, so picking one goes to it.
struct FilesPanel: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession

    var body: some View {
        let pane = session.pane
        let files = pane.key == "scope:\(session.scope)" ? pane.files : []
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !files.isEmpty {
                        HStack {
                            (Text("Files").fontWeight(.semibold) + Text("  \(files.count)").foregroundColor(theme.faint))
                                .font(type.ui(12))
                                .monospacedDigit()
                                .foregroundStyle(theme.dim)
                            Spacer(minLength: 0)
                            LineCounts(additions: pane.additions, deletions: pane.deletions)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: AppConfig.Diff.fileRowHeight)
                    }
                    ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                        ReadOnlyFileRow(session: session, file: file, index: index).id(index)
                    }
                }
                .padding(8)
            }
            .scrollIndicators(.never)
            .onChange(of: pane.current?.file) { _, index in if let index { proxy.scrollTo(index) } }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct ReadOnlyFileRow: View {
    @State private var hovering = false
    let session: DiffSession
    let file: FileDiff
    let index: Int

    var body: some View {
        let on = session.pane.current?.file == index
        Button { session.jump(toFile: index) } label: {
            HStack(spacing: 2) {
                FileLabel(path: file.path, status: file.status, isOn: on)
                StatusLetter(status: file.status)
            }
            .modifier(FileRowFrame(isOn: on, isHovering: hovering))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(file.path)
    }
}

private struct FileLabel: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let path: String
    let status: FileStatus
    let isOn: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(FilePath.name(path))
                .font(type.ui(13))
                .foregroundStyle(isOn ? theme.accentSoftText : theme.text)
                .strikethrough(status == .deleted)
                .layoutPriority(1)
            Text(FilePath.folder(path)).font(type.ui(11)).foregroundStyle(theme.faint)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

private struct StatusLetter: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let status: FileStatus

    var body: some View {
        Text(status.rawValue)
            .font(type.ui(11, .semibold))
            .foregroundStyle(status.color(theme))
            .frame(width: 20)
            .accessibilityLabel(status.label)
    }
}

private struct FileRowFrame: ViewModifier {
    @Environment(\.theme) private var theme
    let isOn: Bool
    let isHovering: Bool

    func body(content: Content) -> some View {
        content
            .padding(.leading, 8)
            .padding(.trailing, 5)
            .frame(height: AppConfig.Diff.fileRowHeight)
            .background(
                RoundedRectangle(cornerRadius: AppConfig.Radius.row, style: .continuous)
                    .fill(isOn ? theme.accentSoft : isHovering ? theme.slot : .clear)
            )
    }
}

private struct CommitBox: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var session: DiffSession

    var body: some View {
        VStack(spacing: 8) {
            // Committing is a shortcut you can change, so it isn't the box's.
            VStack(alignment: .trailing, spacing: 4) {
                TextBox(
                    text: $session.message, isFocused: $session.isWritingMessage, focusToken: session.messageFocus,
                    startsFocused: session.awaitsMessage, minimum: !session.isWritingMessage ? 19 : subject.warning == nil ? 76 : 58
                )
                .overlay(alignment: .topLeading) {
                    if session.message.isEmpty {
                        HStack {
                            Text("Message")
                            Spacer()
                            if !session.isWritingMessage { Text(session.settings.key(for: .message)).font(type.ui(12, .medium)) }
                        }
                        .font(type.ui(13))
                        .foregroundStyle(theme.faint)
                        .allowsHitTesting(false)
                    }
                }
                if subject.warning != nil {
                    Text(subject.label)
                        .font(type.ui(11, .medium))
                        .monospacedDigit()
                        .foregroundStyle(subject.warning == .cutOff ? theme.tag(0).text : theme.tag(1).text)
                        .frame(height: 14)
                        .help(subject.explanation)
                        .accessibilityLabel("\(subject.count) characters. \(subject.explanation)")
                }
            }
            .modifier(FieldFrame(isFocused: session.isWritingMessage, warning: edge))
            .modifier(Shake(times: CGFloat(session.messageShake)))
            .animation(reduceMotion ? nil : .linear(duration: 0.25), value: session.messageShake)
            FilledButton(title: label, isMain: true, hint: session.settings.key(for: .commit), height: 34, isWide: true) { session.commit() }
                .disabled(session.isBusy)
        }
        .padding(10)
        .overlay(alignment: .top) { theme.line.frame(height: 1) }
        .animation(reduceMotion ? nil : .smooth(duration: AppConfig.Motion.quick), value: session.isWritingMessage)
    }

    private var subject: SubjectLength { SubjectLength(session.message) }

    private var edge: Color? {
        switch subject.warning {
        case .cutOff: theme.alarm
        case .long: theme.caution
        case nil: nil
        }
    }

    private var label: String {
        let (staged, all) = (session.staged.count, session.status?.fileCount ?? 0)
        let what = staged > 0 ? plural(staged, "file") : all == 1 ? "1 file" : "all \(all) files"
        return "Commit \(what)" + (session.isOnDefaultBranch ? " to \(session.branch)" : "")
    }
}

private struct Shake: GeometryEffect {
    var times: CGFloat
    var animatableData: CGFloat {
        get { times }
        set { times = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: sin(times * .pi * 4) * 4, y: 0))
    }
}
