import PigeonholeDiff
import SwiftUI

/// Only on a draft, and the brightest thing up there: it's the next step.
struct ReadyButton: View {
    let session: DiffSession
    let height: CGFloat

    var body: some View {
        FilledButton(title: "Ready for review", isMain: true, height: height) { session.markReady() }
            .fixedSize()
            .disabled(session.isBusy)
            .help("This PR is a draft. Take it out of draft so it can be reviewed and merged.")
    }
}

/// Tick people and teams, then ask them. The ticks stay for next time in
/// this repo.
struct ReviewersMenu: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @FocusState private var isFocused: Bool
    @Bindable var session: DiffSession

    var body: some View {
        let rows = session.reviewerRows
        ZStack(alignment: .topTrailing) {
            ClickAway { session.overlay = nil }
            DropPanel(width: AppConfig.Diff.reviewersWidth) {
                TextField("Find a person or team", text: $session.menu.query)
                    .textFieldStyle(.plain)
                    .font(type.ui(13.5))
                    .focused($isFocused)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                theme.line.frame(height: 1).padding(.horizontal, 10).padding(.bottom, 5)
                list(rows)
                theme.line.frame(height: 1).padding(.horizontal, 10).padding(.top, 5)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Remembered for \(session.pullRequest?.repo ?? "this repo")").font(type.ui(12)).foregroundStyle(theme.faint)
                    FilledButton(title: askTitle, isMain: true, hint: "⌘↩", isWide: true) { session.askReviewers() }
                        .disabled(session.reviewersToAsk.isEmpty || session.isBusy)
                }
                .padding(EdgeInsets(top: 10, leading: 8, bottom: 6, trailing: 8))
            }
            .padding(.top, 2)
            .padding(.trailing, 12)
        }
        .onAppear { isFocused = true }
        .onChange(of: session.menu.query) { session.menu.index = 0 }
    }

    private var askTitle: String {
        let people = session.reviewersToAsk
        if session.pickedReviewers.isEmpty { return "Pick someone to ask" }
        if people.isEmpty { return "Already asked" }
        return people.count == 1 ? "Ask \(people[0].name) to review" : "Ask \(people.count) to review"
    }

    private func list(_ rows: [ReviewerChoice]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, choice in
                        row(choice, isLit: index == session.menu.index)
                            .onHover { if $0 { session.menu.index = index } }
                            .id(choice.id)
                    }
                    if let error = session.reviewersError {
                        Text(error).foregroundStyle(theme.danger).fixedSize(horizontal: false, vertical: true).padding(10)
                    } else if session.reviewerChoices == nil {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 14)
                    } else if rows.isEmpty {
                        Text(session.menu.query.isEmpty ? "Nobody else can review here" : "Nobody matches")
                            .foregroundStyle(theme.faint).frame(maxWidth: .infinity).padding(.vertical, 22)
                    }
                }
                .font(type.ui(13))
            }
            .scrollIndicators(.never)
            .frame(maxHeight: AppConfig.Diff.reviewersListHeight)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: session.menu.index) { _, index in if rows.indices.contains(index) { proxy.scrollTo(rows[index].id) } }
        }
    }

    private func row(_ choice: ReviewerChoice, isLit: Bool) -> some View {
        let isPicked = session.pickedReviewers.contains { $0.id == choice.id }
        let state: String? = switch session.verdict(of: choice) {
        case .waiting: "Asked"
        case .approved: "Approved"
        case .changesRequested: "Asked for changes"
        case nil: nil
        }
        return Button { session.toggle(choice) } label: {
            HStack(spacing: 9) {
                Avatar(person: choice.person, size: 22)
                Text(choice.name).foregroundStyle(isLit ? theme.accentSoftText : theme.text).layoutPriority(1)
                Text(state ?? choice.detail).font(type.ui(12)).foregroundStyle(theme.faint)
                Spacer(minLength: 4)
                if isPicked { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.accent) }
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isLit ? theme.accentSoft : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}
