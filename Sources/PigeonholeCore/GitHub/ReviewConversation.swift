import Foundation
import PigeonholeDiff

/// One time someone went over the PR, whatever they left behind.
struct PullRequestReview: Identifiable, Equatable, Sendable {
    enum Verdict: String, Sendable {
        case approved = "APPROVED", changesRequested = "CHANGES_REQUESTED", commented = "COMMENTED", dismissed = "DISMISSED"
    }

    let id: String
    let author: Person
    let date: Date
    let verdict: Verdict
}

/// One entry on the PR's page: a comment on the PR, a review with its line
/// comments inside, or a line comment whose review we don't have.
struct ConversationItem: Identifiable, Equatable {
    let id: String
    let date: Date
    var review: PullRequestReview?
    var words: Comment?
    var threads: [CommentThread] = []

    /// Where to scroll to for a thread. The first goes to the top of the
    /// review, so you can see whose it is.
    func place(of thread: CommentThread.ID) -> String? {
        guard let index = threads.firstIndex(where: { $0.id == thread }) else { return nil }
        return index == 0 ? id : "thread \(thread)"
    }
}

extension PullRequestDetails {
    func conversation(showsResolved: Bool = false) -> [ConversationItem] {
        let known = Set(reviews.map(\.id))
        let shown = threads.filter { showsResolved || !$0.isResolved }
        let inside = Dictionary(grouping: shown.filter { $0.path != nil }) { $0.review.flatMap { known.contains($0) ? $0 : nil } }
        let words = shown.filter { $0.path == nil }
        let fromReviews = reviews.compactMap { review -> ConversationItem? in
            let item = ConversationItem(
                id: review.id, date: review.date, review: review,
                words: words.first { $0.id == review.id }?.comments.first, threads: inside[review.id] ?? []
            )
            // GitHub makes an empty review for every reply. Those say nothing.
            return item.words == nil && item.threads.isEmpty ? nil : item
        }
        let comments = words.filter { !known.contains($0.id) }.map { ConversationItem(id: $0.id, date: $0.comments[0].date, words: $0.comments[0]) }
        let alone = (inside[nil] ?? []).map { ConversationItem(id: $0.id, date: $0.comments[0].date, threads: [$0]) }
        return (fromReviews + comments + alone).sorted { $0.date < $1.date }
    }
}

/// A line of the code a comment is about.
struct ExcerptLine: Equatable, Sendable {
    let kind: DiffCell.Kind
    let text: String
    let number: Int

    /// The end of the hunk GitHub sends, since the comment is on its last
    /// line. Kept from then, so it still makes sense once the code moves on.
    static func excerpt(of hunk: String, count: Int = AppConfig.Diff.excerptLines) -> [ExcerptLine] {
        let lines = hunk.components(separatedBy: "\n")
        guard let start = lines.first?.firstMatch(of: #/^@@ -(\d+)(?:,\d+)? \+(\d+)/#), var old = Int(start.1), var new = Int(start.2) else { return [] }
        var found: [ExcerptLine] = []
        for line in lines.dropFirst() {
            let text = String(line.dropFirst())
            switch line.first {
            case "-":
                found.append(ExcerptLine(kind: .removed, text: text, number: old))
                old += 1
            case "+":
                found.append(ExcerptLine(kind: .added, text: text, number: new))
                new += 1
            case "\\": break
            default:
                found.append(ExcerptLine(kind: .context, text: text, number: new))
                (old, new) = (old + 1, new + 1)
            }
        }
        return found.suffix(min(count, AppConfig.Diff.longestExcerpt))
    }
}
