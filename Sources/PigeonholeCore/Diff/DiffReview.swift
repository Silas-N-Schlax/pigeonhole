import Foundation
import PigeonholeDiff

/// Saying yes, no or just something about a PR.
extension DiffSession {
    var canReview: Bool { details?.state == .open }

    /// GitHub lets you comment on your own PR, but not judge it.
    var isOwnPullRequest: Bool { details?.author.login == viewer.login }

    var reviewText: String {
        get { drafts[reviewKey] ?? "" }
        set { drafts[reviewKey] = newValue.isEmpty ? nil : newValue }
    }

    private var reviewKey: String { "review " + (details?.id ?? "") }

    /// Only an approval can go without words.
    func canSubmitReview(_ verdict: ReviewVerdict) -> Bool {
        guard canReview, !isBusy, verdict == .comment || !isOwnPullRequest else { return false }
        return verdict == .approve || !reviewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func submitReview(_ verdict: ReviewVerdict) {
        guard canSubmitReview(verdict), let id = details?.id else { return }
        let (text, key, commit) = (reviewText, reviewKey, reviewHead)
        // Busy from this moment, so a double press can't send it twice.
        pending += 1
        Task {
            defer { pending -= 1 }
            guard await send({ try await $0.review(id, verdict: verdict, body: text, commit: commit) }) else { return }
            // What you've typed since it left isn't sent yet.
            if (drafts[key] ?? "") == text {
                drafts[key] = nil
                if overlay == .review { overlay = nil }
            }
            show(verdict.done)
        }
    }
}
