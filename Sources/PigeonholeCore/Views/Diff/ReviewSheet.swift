import PigeonholeDiff
import SwiftUI

/// Write a review, then say what it amounts to.
struct ReviewSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    @State private var editing = TextBoxEditing()
    @State private var isFocused = false
    @Bindable var session: DiffSession

    var body: some View {
        SheetScrim(close: { session.overlay = nil }) {
            VStack(alignment: .leading, spacing: 14) {
                heading
                box
                buttons
            }
            .padding(20)
            .frame(maxWidth: AppConfig.Diff.reviewWidth)
        }
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Review").font(type.ui(16, .semibold)).foregroundStyle(theme.text)
                if let pr = session.details {
                    Text("\(pr.title.withoutTicks) #\(String(pr.number))").font(type.ui(13)).foregroundStyle(theme.faint).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            SmallButton(symbol: "xmark", help: "Close and keep what you wrote (esc)") { session.overlay = nil }
        }
    }

    private var box: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextBox(
                text: $session.reviewText, isFocused: $isFocused, startsFocused: true, minimum: 120, maximum: 320, editing: editing,
                submit: { session.submitReview(.comment) }
            )
            .overlay(alignment: .topLeading) {
                if session.reviewText.isEmpty { Text("Write a review").font(type.ui(13)).foregroundStyle(theme.faint).allowsHitTesting(false) }
            }
            HStack(spacing: 1) {
                ForEach(MarkdownEditing.allCases, id: \.self) { format in
                    SmallButton(symbol: format.symbol, help: format.help) { editing.apply(format) }
                }
            }
        }
        .modifier(FieldFrame(isFocused: isFocused))
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if session.isOwnPullRequest {
                Text("You can only comment on your own PR").font(type.ui(12.5)).foregroundStyle(theme.faint)
            }
            Spacer(minLength: 0)
            button(.comment, help: "Say something without approving or blocking (⌘↩)")
            button(.requestChanges, help: "Ask for changes before this merges")
            button(.approve, help: "Say this is good to merge. Writing something is optional.")
        }
    }

    private func button(_ verdict: ReviewVerdict, help: String) -> some View {
        FilledButton(title: verdict.title, isMain: verdict == .approve, height: 34) { session.submitReview(verdict) }
            .fixedSize()
            .disabled(!session.canSubmitReview(verdict))
            .help(help)
    }
}
