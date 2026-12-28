import PigeonholeDiff
import SwiftUI

struct StashSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var name = ""
    @State private var isNaming = false
    let session: DiffSession

    var body: some View {
        SheetScrim(close: { session.overlay = nil }) {
            HStack(spacing: 0) {
                side.frame(width: 290)
                theme.line.frame(width: 1)
                detail
            }
            .frame(maxWidth: AppConfig.Diff.stashSize.width, maxHeight: AppConfig.Diff.stashSize.height)
        }
    }

    private var side: some View {
        VStack(spacing: 0) {
            (Text("Stashes").fontWeight(.semibold) + Text("  \(session.stashes.count)").foregroundColor(theme.faint))
                .font(type.ui(12))
                .foregroundStyle(theme.dim)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            ScrollViewReader { list in ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(session.stashes) { stash in
                        let on = stash.id == session.selectedStash
                        Button { session.select(stash) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(stash.name).font(type.ui(13)).foregroundStyle(on ? theme.accentSoftText : theme.text)
                                Text(Age.short(from: stash.date, to: .now)).font(type.ui(11)).foregroundStyle(theme.faint)
                            }
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                            .padding(.horizontal, 8)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? theme.accentSoft : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.never)
            .onChange(of: session.selectedStash) { _, id in if let id { list.scrollTo(id) } }
            }
            let count = session.status?.fileCount ?? 0
            VStack(spacing: 8) {
                TextBox(text: $name, isFocused: $isNaming, submit: save)
                    .overlay(alignment: .topLeading) {
                        if name.isEmpty { Text("Name it (optional)").font(type.ui(13)).foregroundStyle(theme.faint).allowsHitTesting(false) }
                    }
                    .modifier(FieldFrame(isFocused: isNaming))
                FilledButton(title: count == 0 ? "Nothing to stash" : "Stash \(plural(count, "changed file"))", height: 34, isWide: true, action: save)
                    .disabled(count == 0 || session.isBusy)
            }
            .padding(10)
            .overlay(alignment: .top) { theme.line.frame(height: 1) }
        }
    }

    private func save() {
        guard session.status?.isClean == false else { return }
        session.stash(named: name.components(separatedBy: .newlines).joined(separator: " "))
        name = ""
    }

    private var detail: some View {
        VStack(spacing: 0) {
            HStack {
                Text(session.stash?.name ?? "").font(type.ui(13, .semibold)).foregroundStyle(theme.text).lineLimit(1)
                Spacer(minLength: 8)
                SmallButton(symbol: "xmark", help: "Close (esc)") { session.overlay = nil }
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .frame(height: 42)
            if let stash = session.stash {
                CodeView(content: content)
                HStack(spacing: 10) {
                    QuietButton(help: "Delete this stash", action: { session.drop(stash) }) { Text("Delete") }
                    Spacer()
                    FilledButton(title: "Apply") { session.unstash(stash, keep: true) }.help("Bring it back and keep the stash")
                    FilledButton(title: "Pop", isMain: true) { session.unstash(stash, keep: false) }.help("Bring it back and drop the stash")
                }
                .disabled(session.isBusy)
                .padding(.leading, 12)
                .padding(.trailing, 16)
                .padding(.vertical, 14)
                .overlay(alignment: .top) { theme.line.frame(height: 1) }
            } else {
                Text("No stashes").font(type.ui(13)).foregroundStyle(theme.faint).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var content: CodeContent {
        var content = CodeContent()
        content.key = session.stashPane.key
        content.version = session.stashPane.version
        content.files = session.stashPane.files
        content.rows = session.stashPane.rows
        content.styles = session.stashPane.styles
        content.wraps = session.settings.wraps
        content.codeSize = session.settings.codeSize
        return content
    }
}
