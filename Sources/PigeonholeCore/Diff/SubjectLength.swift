import Foundation

/// How long a commit's first line is. Only ever a warning: nothing here
/// stops a commit.
struct SubjectLength: Equatable {
    enum Warning { case long, cutOff }

    let count: Int

    /// Counts what git will keep, so spaces around the message don't.
    init(_ message: String) {
        let kept = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = kept.split(whereSeparator: \.isNewline).first ?? ""
        count = String(first).trimmingCharacters(in: .whitespaces).count
    }

    var warning: Warning? {
        if count > AppConfig.Diff.subjectCutoff { return .cutOff }
        return count > AppConfig.Diff.subjectAdvice ? .long : nil
    }

    /// The count against the limit it went past, like "58/50".
    var label: String {
        "\(count)/\(warning == .cutOff ? AppConfig.Diff.subjectCutoff : AppConfig.Diff.subjectAdvice)"
    }

    var explanation: String {
        warning == .cutOff
            ? "GitHub cuts a commit's name off after \(AppConfig.Diff.subjectCutoff) characters"
            : "A commit's name reads best in \(AppConfig.Diff.subjectAdvice) characters or fewer"
    }
}
