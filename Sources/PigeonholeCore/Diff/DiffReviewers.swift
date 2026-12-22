import Foundation
import PigeonholeDiff

/// Getting a PR in front of people: out of draft, and who to ask.
extension DiffSession {
    var canMarkReady: Bool {
        guard let details else { return false }
        return details.state == .open && details.isDraft && details.canUpdate
    }

    func markReady() {
        guard canMarkReady, !isBusy, let id = details?.id else { return }
        // Busy from this moment, so a double press can't send it twice.
        pending += 1
        Task {
            defer { pending -= 1 }
            guard await send({ try await $0.markReady(id) }) else { return }
            details?.isDraft = false
            show("Ready for review")
        }
    }

    // MARK: - Reviewers

    var canAskReviewers: Bool { details?.state == .open && details?.canAskReviewers == true }

    var pickedReviewers: [ReviewerChoice] { settings.reviewers[pullRequest?.fullRepo ?? ""] ?? [] }

    /// What the menu lists: this repo's picks, then teams, then people.
    var reviewerRows: [ReviewerChoice] {
        let known = reviewerChoices ?? []
        let ids = Set(known.map(\.id))
        // A pick shows up before GitHub answers, or if it's gone since, so
        // you can always untick it.
        let all = pickedReviewers.filter { !ids.contains($0.id) } + known
        let query = menu.query.trimmingCharacters(in: .whitespaces)
        let shown = all.filter {
            ($0.isTeam || $0.name != details?.author.login)
                && (query.isEmpty || "\($0.name) \($0.detail)".localizedCaseInsensitiveContains(query))
        }
        return shown.filter { leadingReviewers.contains($0.id) } + shown.filter { !leadingReviewers.contains($0.id) }
    }

    func verdict(of choice: ReviewerChoice) -> Reviewer.Verdict? { details?.reviewers.first { $0.id == choice.id }?.verdict }

    /// Leaves out anyone still to answer, or who has said yes already.
    var reviewersToAsk: [ReviewerChoice] {
        pickedReviewers.filter {
            let verdict = verdict(of: $0)
            return (verdict == nil || verdict == .changesRequested) && ($0.isTeam || $0.name != details?.author.login)
        }
    }

    func toggle(_ choice: ReviewerChoice) {
        guard let repo = pullRequest?.fullRepo else { return }
        settings.toggle(choice, in: repo)
    }

    func askReviewers() {
        let people = reviewersToAsk
        guard canAskReviewers, !isBusy, !people.isEmpty, let id = details?.id else { return }
        pending += 1
        Task {
            defer { pending -= 1 }
            guard await send({ try await $0.ask(people, toReview: id) }) else { return }
            if overlay == .reviewers { overlay = nil }
            show("Asked \(people.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) to review")
        }
    }

    func loadReviewers() async {
        guard let pr = pullRequest else { return }
        reviewersError = nil
        do {
            reviewerChoices = try await services.client().fetchReviewers(owner: pr.owner, repo: pr.repo)
        } catch {
            if !(error is CancellationError) { reviewersError = AppState.describe(error) }
        }
    }
}
