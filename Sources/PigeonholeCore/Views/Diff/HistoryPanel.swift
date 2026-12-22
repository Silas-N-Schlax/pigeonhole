import PigeonholeDiff
import SwiftUI

/// The branch's commits, joined to where it left the main one.
struct HistoryPanel: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let session: DiffSession

    var body: some View {
        let own = session.ownCommits
        let rest = session.history.filter { !$0.isOwn }
        let uncommitted = session.status?.fileCount ?? 0
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !own.isEmpty {
                    everything(session.details?.commitCount ?? own.count)
                    if session.pick == .everything { files(lanes: nil) }
                    Color.clear.frame(height: 14)
                }
                if uncommitted > 0 {
                    Button { session.show(.changes) } label: {
                        Text(plural(uncommitted, "uncommitted file"))
                            .font(type.ui(13))
                            .foregroundStyle(theme.faint)
                            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                            .padding(.leading, 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background { Lanes(dot: .open, own: own.isEmpty ? nil : .start, base: own.isEmpty ? .start : nil) }
                }
                ForEach(Array(own.enumerated()), id: \.element.id) { index, commit in
                    let lanes = Lanes(
                        dot: commit.isPushed ? .own : .open, own: index == 0 && uncommitted == 0 ? .start : .through,
                        base: rest.isEmpty ? nil : index == 0 ? .start : .through
                    )
                    row(commit, lanes: lanes)
                    if session.pick == .commit(commit.id) { files(lanes: Lanes(dot: nil, own: .through, base: rest.isEmpty ? nil : .through)) }
                }
                ForEach(Array(rest.enumerated()), id: \.element.id) { index, commit in
                    let isFirst = index == 0
                    row(commit, lanes: Lanes(
                        dot: .base, own: isFirst && !own.isEmpty ? .joins : nil,
                        base: index == rest.count - 1 ? (isFirst && own.isEmpty && uncommitted == 0 ? nil : .end) : isFirst && own.isEmpty && uncommitted == 0 ? .start : .through
                    ), chip: isFirst ? session.baseRef.map(FilePath.name) : nil)
                    if session.pick == .commit(commit.id) { files(lanes: Lanes(dot: nil, own: nil, base: index == rest.count - 1 ? nil : .through)) }
                }
            }
            .padding(8)
        }
        .scrollIndicators(.never)
    }

    private func everything(_ count: Int) -> some View {
        let on = session.pick == .everything
        return Button { session.select(.everything) } label: {
            HStack {
                Text(session.pullRequest == nil ? "Everything on this branch" : "Everything in this PR")
                    .foregroundStyle(on ? theme.accentSoftText : theme.text)
                Spacer(minLength: 4)
                Text(plural(count, "commit")).monospacedDigit().foregroundStyle(theme.faint)
            }
            .font(type.ui(13))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? theme.accentSoft : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ commit: Commit, lanes: Lanes, chip: String? = nil) -> some View {
        CommitRow(commit: commit, isOn: session.pick == .commit(commit.id), chip: chip, lanes: lanes) { session.select(.commit(commit.id)) }
    }

    /// The files of whatever's picked. Click one to jump to it.
    @ViewBuilder private func files(lanes: Lanes?) -> some View {
        let isReady = session.pane.key == "history:\(session.pick)"
        ForEach(Array((isReady ? session.pane.files : []).enumerated()), id: \.element.id) { index, file in
            Button { session.jump(toFile: index) } label: {
                HStack {
                    Text(FilePath.name(file.path)).font(type.ui(12.5)).foregroundStyle(theme.dim).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(file.status.rawValue).font(type.ui(11, .semibold)).foregroundStyle(file.status.color(theme)).frame(width: 20)
                }
                .padding(.leading, lanes == nil ? 14 : 40)
                .padding(.trailing, 5)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background { lanes }
            .help(file.path)
        }
    }
}

private struct CommitRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var hovering = false
    let commit: Commit
    let isOn: Bool
    let chip: String?
    let lanes: Lanes
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(commit.subject).font(type.ui(13)).foregroundStyle(isOn ? theme.accentSoftText : theme.text)
                    Text([commit.author, Age.short(from: commit.date, to: .now), commit.isPushed ? nil : "not pushed"].compactMap { $0 }.joined(separator: " · "))
                        .font(type.ui(11))
                        .foregroundStyle(theme.faint)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let chip {
                    Text(chip).font(type.ui(11, .medium)).foregroundStyle(theme.dim).lineLimit(1)
                        .padding(.horizontal, 8).frame(height: 20).background(Capsule().fill(theme.seg))
                }
            }
            .padding(.leading, 40)
            .padding(.trailing, 8)
            .frame(height: AppConfig.Diff.commitRowHeight)
            .background { lanes }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isOn ? theme.accentSoft : hovering ? theme.slot : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(commit.subject)
    }
}

/// The two lines beside the commits: this branch's, and the one it's from.
private struct Lanes: View {
    enum Mark { case own, open, base }
    enum Reach { case start, through, end, joins }

    @Environment(\.theme) private var theme
    let dot: Mark?
    let own: Reach?
    let base: Reach?

    private static let baseX: CGFloat = 10
    private static let ownX: CGFloat = 24

    var body: some View {
        Canvas { context, size in
            let middle = size.height / 2
            func line(_ x: CGFloat, _ reach: Reach, _ color: Color, _ width: CGFloat) {
                var path = Path()
                switch reach {
                case .start: path.move(to: CGPoint(x: x, y: middle)); path.addLine(to: CGPoint(x: x, y: size.height))
                case .through: path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height))
                case .end: path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: middle))
                case .joins:
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addCurve(to: CGPoint(x: Self.baseX, y: middle), control1: CGPoint(x: x, y: middle * 0.75), control2: CGPoint(x: Self.baseX, y: middle * 0.45))
                }
                context.stroke(path, with: .color(color), lineWidth: width)
            }
            if let base { line(Self.baseX, base, theme.ringStrong, 1.5) }
            if let own { line(Self.ownX, own, theme.accent, 2) }
            guard let dot else { return }
            let x = dot == .base || own == nil ? Self.baseX : Self.ownX
            let size: CGFloat = dot == .base ? 9 : 10
            let circle = Path(ellipseIn: CGRect(x: x - size / 2, y: middle - size / 2, width: size, height: size))
            switch dot {
            case .own: context.fill(circle, with: .color(theme.accent))
            case .base: context.fill(circle, with: .color(theme.faint))
            case .open:
                context.fill(circle, with: .color(theme.window))
                context.stroke(circle, with: .color(own == .start ? theme.faint : theme.accent), lineWidth: 2)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
