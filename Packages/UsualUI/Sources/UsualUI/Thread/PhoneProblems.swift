#if os(iOS)
    import HermesKit
    import SwiftUI

    /// The foot of a failure: what went wrong, in the provider's words and with its code, folded
    /// away, and Dismiss beside it.
    struct ProblemFoot: View {
        let detail: String?
        let code: ErrorCode?
        let dismiss: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                if detail != nil || code != nil {
                    UnfoldingLine(title: Text("What Went Wrong")) {
                        VStack(alignment: .leading, spacing: 8) {
                            if let detail { DecisionText(text: detail, isQuiet: true).textSelection(.enabled) }
                            if let code { PhoneErrorCode(code: code) }
                        }
                    }
                }
                Button("Dismiss", action: dismiss)
                    .wordAction(tint: Theme.secondaryInk)
                    .accessibilityHint(Text("Hides this. A note of it stays in the chat."))
            }
        }
    }

    /// An error's code, to copy or report.
    private struct PhoneErrorCode: View {
        let code: ErrorCode
        @Environment(\.reportProblem) private var reportProblem
        @State private var copied = false

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: code.rawValue)
                    .scaledFont(size: 14, design: .monospaced)
                    .foregroundStyle(Theme.secondaryInk)
                    .textSelection(.enabled)
                    .accessibilityLabel(Text("Error code \(code.rawValue)"))
                WordActions {
                    Button(copied ? "Copied" : "Copy Code") {
                        ReportPasteboard.copy(code.rawValue)
                        copied = true
                    }
                    if let reportProblem {
                        Button("Report a Problem") { reportProblem(code) }
                            .accessibilityHint(Text("Opens a report with this code to read before sending"))
                    }
                }
                .wordAction(tint: Theme.primary)
            }
        }
    }

    extension LostTurnCard {
        var note: some View {
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return ReplyProblemNote(
                symbol: "exclamationmark.arrow.circlepath", status: "Unfinished reply",
                title: Text("Lost in a gateway restart")
            ) {
                if !text.isEmpty {
                    let rightToLeft = TextDirection.of(text) == .rightToLeft
                    Text(verbatim: text)
                        .scaledFont(size: 17)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(4)
                        .naturalTextDirection()
                        .padding(.leading, 14)
                        .overlay(alignment: .leading) {
                            Theme.border.frame(width: 2).accessibilityHidden(true)
                        }
                        .mirrored(rightToLeft)
                        .accessibilityLabel(Text("Your message: \(text)"))
                }
                DecisionText(
                    text: String(
                        localized:
                            "The gateway restarted mid-reply, so this may not have finished. Discard it to send what's waiting."
                    ), isQuiet: true)
                if let unavailable { DecisionNotice(text: unavailable) }
                Button("Discard", action: discard)
                    .mainAction(symbol: "xmark")
                    .disabled(unavailable != nil)
                if !text.isEmpty { CopyMessageButton(text: text) }
            }
        }
    }

    /// Keeps the words of a message about to be let go, to send again.
    private struct CopyMessageButton: View {
        let text: String
        @State private var copied = false

        var body: some View {
            Button(copied ? "Copied" : "Copy Message") {
                ReportPasteboard.copy(text)
                copied = true
            }
            .wordAction()
        }
    }
#endif
