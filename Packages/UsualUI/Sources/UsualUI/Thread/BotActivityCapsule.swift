import HermesKit
import SwiftUI

/// iPhone: what a Bot's capsule tells, which is only that the Bot is at work. It has no room for a tool,
/// so none can show there: what the Bot does is in the list it opens.
enum BotWork: Equatable {
    case working, stopping, offline

    /// `nil` beside an answer being written, which shows for itself that the Bot is at work.
    init?(in state: ThreadState, besideAnswer: Bool, isStopping: Bool, isOffline: Bool) {
        let progress = SessionProgress.now(
            in: state, isWriting: false, isStopping: isStopping, isOffline: isOffline)
        if progress.isStill {
            self = .offline
        } else if progress.isUrgent {
            self = .stopping
        } else if besideAnswer, progress.symbol == nil {
            // Only a running tool or helper has an icon. The answer waits for those.
            return nil
        } else {
            self = .working
        }
    }

    /// In place of the dots, where they wouldn't say enough.
    var words: String? {
        switch self {
        case .working: nil
        case .stopping: String(localized: "Stopping…")
        // The name says the link is down. This says what that means for the reply.
        case .offline: String(localized: "Waiting to reconnect…")
        }
    }

    func spoken(by name: String) -> String {
        words.map { "\(name), \($0)" } ?? String(localized: "\(name) is working")
    }
}

#if os(iOS)
    /// iPhone: a Bot at work, where its reply will be: its face looking about, three quiet dots, and how
    /// long it has gone. It stays the same whatever the Bot does. A tap opens the steps so far inside the
    /// same surface (`ToolActivityList`). The Mac's is `BotLiveRow`, and a session has no capsule.
    struct BotActivityCapsule: View {
        let contact: Contact
        let work: BotWork
        let since: Date?
        /// `nil` with nothing to open: no tool yet, or the Advanced view, which lists the steps itself.
        let tools: ReplyTools?
        /// Opened by you: brought into sight if it opened under the message box (`FoldReveal`).
        @State private var revealing = false
        @Environment(\.foldReveal) private var foldReveal
        @Environment(\.openToolLists) private var lists
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        /// Half its height with one line, so it's a capsule until it opens or its words wrap.
        private static let radius: CGFloat = 22
        private static let shape = RoundedRectangle(cornerRadius: radius, style: .circular)

        private var showsTools: Bool { tools.map { lists?.isOpen($0.id) == true } ?? false }

        var body: some View {
            surface
                .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: work)
                // A step that comes while the list is open moves the rest aside.
                .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: tools)
                .revealsInConversation($revealing)
                .padding(.trailing, Theme.agentSideRoom)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var surface: some View {
            VStack(alignment: .leading, spacing: 0) {
                // Always a button, so the face isn't made again when the first tool gives it something to open.
                Button(action: toggle) { line }
                    .buttonStyle(.clickable)
                    .allowsHitTesting(tools != nil)
                    .accessibilityLabel(Text(verbatim: work.spoken(by: contact.name)))
                    .accessibilityValue(
                        tools == nil ? Text(verbatim: "") : showsTools ? Text("Expanded") : Text("Collapsed")
                    )
                    .accessibilityHint(tools == nil ? Text(verbatim: "") : Text("Shows the tools used so far"))
                    .accessibilityRemoveTraits(tools == nil ? .isButton : [])
                if let tools {
                    ToolFold(isOpen: showsTools, opensWidth: true) {
                        ToolActivityList(tools: tools)
                            .padding(EdgeInsets(top: 4, leading: 13, bottom: 14, trailing: 16))
                    } opened: {
                        revealing = foldReveal != nil
                    }
                }
            }
            .background { BotBubble(shape: Self.shape) }
            .testFrame("botLive")
            .overlay(alignment: .topTrailing) {
                // Beside the capsule, which so keeps its width when there's first something to open.
                if tools != nil { opener.alignmentGuide(.trailing) { $0[.leading] } }
            }
        }

        private func toggle() {
            if let tools { lists?.toggle(tools.id) }
        }

        private var line: some View {
            HStack(spacing: 9) {
                AgentAvatar(
                    contact: contact.with(activity: .idle), size: 26, showsStatus: false, gestures: work == .working)
                if let words = work.words {
                    Text(verbatim: words)
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                } else {
                    WorkingDots(color: Theme.ink, moves: true, isQuiet: true).transition(.opacity)
                }
                if let since, work != .offline {
                    SessionElapsed(since: since, isParted: work.words != nil).foregroundStyle(Theme.secondaryInk)
                }
            }
            .scaledFont(size: 15)
            .padding(.leading, 9)
            .padding(.trailing, 15)
            .padding(.vertical, 9)
            .frame(minHeight: Self.radius * 2)
            .contentShape(Rectangle())
        }

        /// The same tap as the capsule's, which VoiceOver already has.
        private var opener: some View {
            Button(action: toggle) {
                Image(systemName: "chevron.down")
                    .scaledFont(size: 10, weight: .semibold)
                    .foregroundStyle(Theme.secondaryInk)
                    .rotationEffect(.degrees(showsTools ? 180 : 0))
                    .animation(reduceMotion ? nil : ToolFoldMotion.spring, value: showsTools)
                    .frame(width: Theme.agentSideRoom, height: Self.radius * 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.clickable)
            .accessibilityHidden(true)
            .transition(.opacity)
        }
    }
#endif
