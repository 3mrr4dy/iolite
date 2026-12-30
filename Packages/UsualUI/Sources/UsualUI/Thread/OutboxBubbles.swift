import HermesKit
import SwiftUI

/// The messages you wrote while the chat couldn't reach the gateway, at the end of the chat in the
/// order they'll go. Each says whether it waits, is on its way, or wasn't sent. One that wasn't
/// has Retry, Edit and Delete under it, on the Mac on one line with the last two in ⋯; one still waiting has Edit and Delete in its menu.
struct OutboxBubbles: View {
    let thread: ChatThread
    /// `thread.outbox`, read once by the transcript.
    let messages: [QueuedMessage]

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ForEach(messages) { message in
                OutboxBubble(message: message, thread: thread)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct OutboxBubble: View {
    let message: QueuedMessage
    let thread: ChatThread

    var body: some View {
        let status = thread.status(of: message)
        VStack(alignment: .trailing, spacing: 4) {
            UserBubble(text: message.text)
                // Not sent yet: paler than what has gone.
                .opacity(isNotSent(status) ? 1 : 0.6)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Your message: \(message.text)"))
                .accessibilityValue(Text(words(for: status)))
            statusLine(status)
        }
        .contextMenu {
            if thread.canChange(message) {
                if isNotSent(status) {
                    Button("Retry", systemImage: "arrow.clockwise") { thread.retry(message) }
                } else if thread.canRetry(message) {
                    Button("Send", systemImage: "arrow.up") { thread.retry(message) }
                }
                Button("Edit", systemImage: "pencil") { thread.editUnsent(message) }
                Button("Delete", systemImage: "trash", role: .destructive) { thread.deleteUnsent(message) }
            }
        }
        .accessibilityElement(children: .contain)
        .transition(.settle)
    }

    @ViewBuilder private func statusLine(_ status: OutboxStatus?) -> some View {
        if case .notSent(let reason) = status {
            #if os(macOS)
                notSentLine(reason)
            #else
                VStack(alignment: .trailing, spacing: 4) {
                    Label("Not sent", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(Theme.danger)
                        .font(.subheadline.weight(.semibold))
                    Text(reason)
                        .foregroundStyle(Theme.secondaryInk)
                        .font(.subheadline)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 18) {
                        action("Edit", hint: "Moves it to the message box") { thread.editUnsent(message) }
                        action("Retry", hint: "Sends it again, first") { thread.retry(message) }
                        Menu {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                thread.deleteUnsent(message)
                            }
                        } label: {
                            Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Unsent message actions")
                    }
                    .foregroundStyle(Theme.primary)
                }
                .padding(.top, 6)
            #endif
        } else if status == .heldByStop {
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: "pause.circle")
                    Text(words(for: status))
                }
                .scaledFont(size: 12)
                .foregroundStyle(Theme.secondaryInk)
                .accessibilityHidden(true)
                if thread.canRetry(message) {
                    action("Send", hint: "Sends the queued messages now, in order") { thread.retry(message) }
                }
            }
        } else {
            HStack(spacing: 4) {
                if status == .sending {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "clock")
                }
                Text(words(for: status))
            }
            .scaledFont(size: 12)
            .foregroundStyle(Theme.secondaryInk)
            .accessibilityHidden(true)
        }
    }

    #if os(macOS)
        private func notSentLine(_ reason: String) -> some View {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(Theme.danger)
                        .accessibilityHidden(true)
                    Text("Not sent").foregroundStyle(Theme.danger).fixedSize()
                    Text(verbatim: reason)
                        .foregroundStyle(Theme.secondaryInk)
                        .truncationMode(.tail)
                        .tip(reason, hint: false)
                }
                .scaledFont(size: 12)
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                action("Retry", hint: "Sends it again, first") { thread.retry(message) }
                    .fixedSize()
                    .padding(.leading, 2)
                Menu {
                    // Whole here, where the line cuts a long one.
                    Section(reason) {
                        Button("Edit", systemImage: "pencil") { thread.editUnsent(message) }
                        Button("Delete", systemImage: "trash", role: .destructive) { thread.deleteUnsent(message) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .scaledFont(size: 12, weight: .medium)
                        .zoomedFrame(width: 24, height: 24)
                }
                .menuStyle(.button)
                .buttonStyle(.bare)
                .clickable()
                .menuIndicator(.hidden)
                .foregroundStyle(Theme.secondaryInk)
                .fixedSize()
                .tip("More")
                .accessibilityLabel(Text("Unsent message actions"))
                // The dots, not their frame, end under the bubble's edge.
                .padding(.trailing, -5)
            }
        }
    #endif

    private func isNotSent(_ status: OutboxStatus?) -> Bool {
        if case .notSent = status { return true }
        return false
    }

    private func words(for status: OutboxStatus?) -> String {
        switch status {
        case .waitingForGateway: String(localized: "Queued until you're connected")
        case .waitingBehind: String(localized: "Queued behind the message above")
        case .waitingForReply: String(localized: "Queued until the reply ends")
        case .heldByStop: String(localized: "Queued. It goes with your next message.")
        case .sending, nil: String(localized: "Sending…")
        case .notSent(let reason): String(localized: "Not sent. \(reason)")
        }
    }

    private func action(_ title: LocalizedStringKey, hint: LocalizedStringKey, perform: @escaping () -> Void)
        -> some View
    {
        Button(action: perform) {
            #if os(iOS)
                Text(title).font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            #else
                Text(title)
            #endif
        }
        .buttonStyle(.clickable(.borderless))
        .scaledFont(size: 12, weight: .semibold)
        .foregroundStyle(Theme.ink)
        .accessibilityHint(Text(hint))
    }
}
