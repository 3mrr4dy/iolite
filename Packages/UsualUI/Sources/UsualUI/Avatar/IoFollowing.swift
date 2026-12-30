#if os(iOS)
    import HermesKit
    import SwiftUI

    extension EnvironmentValues {
        /// What Io shows in the main Bot's open chat, which knows more than its `Contact.Activity`.
        @Entry var ioLook: IoMark.Look?
    }

    /// Io in the header of the main Bot's chat: tools at work apart from waiting on the model, and for
    /// a moment, a reply that finished well. A view of its own, so words streaming in rebuild only this.
    struct IoFollowing: ViewModifier {
        /// `nil` in any other chat, which this leaves alone.
        let thread: ChatThread?
        @State private var showsDone = false
        @Environment(\.gatewayOnline) private var isOnline
        @Environment(\.scenePhase) private var scenePhase

        private static let doneLasts: Duration = .milliseconds(1_600)

        func body(content: Content) -> some View {
            let turn = thread.map { IoTurn($0, isWatched: isOnline && scenePhase == .active) }
            content
                .environment(\.ioLook, showsDone && turn?.finishedReply != nil ? .done : turn?.look)
                .onChange(of: turn) { old, new in
                    guard let old, let new else { return showsDone = false }
                    showsDone = new.succeeded(after: old)
                }
                .task(id: showsDone) {
                    guard showsDone else { return }
                    try? await Task.sleep(for: Self.doneLasts)
                    if !Task.isCancelled { showsDone = false }
                }
                .onDisappear { showsDone = false }
        }
    }

    /// The little of a chat that Io follows.
    struct IoTurn: Equatable {
        let chat: Contact.ID
        /// Goes up as the transcript loads afresh, which isn't a reply ending.
        let load: Int
        let turnsEnded: Int
        let isWatched: Bool
        let isRunning: Bool
        let isStopping: Bool
        let usesTools: Bool
        /// The last reply, if it's known to be whole (`finishedReply(in:)`).
        let finishedReply: TranscriptItem.ID?

        @MainActor init(_ thread: ChatThread, isWatched: Bool) {
            let state = thread.state
            chat = thread.contactID
            load = thread.transcriptLoad
            turnsEnded = thread.turnsEnded
            self.isWatched = isWatched && thread.phase == .ready && !thread.isCatchingUp
            isRunning = state.isRunning
            isStopping = thread.isStopping
            usesTools =
                state.isRunning
                && (SessionProgress.steps(in: state).contains { $0.state == .running }
                    || state.live.helpers.contains(where: \.isRunning))
            finishedReply = thread.lastConfirmedTurn == turnsEnded ? Self.finishedReply(in: state) : nil
        }

        var look: IoMark.Look? {
            guard isRunning, !isStopping else { return nil }
            return usesTools ? .working : .thinking
        }

        /// A reply this device watched run and saw end well. Anything less, such as a stop, a
        /// failure, a drop, a load or words that only stopped coming, isn't one.
        func succeeded(after old: IoTurn) -> Bool {
            old.chat == chat && old.load == load && old.isWatched && isWatched
                && old.isRunning && !old.isStopping && !isRunning
                && turnsEnded == old.turnsEnded + 1 && finishedReply != nil
        }

        /// Keep the response visible only for a confirmed reply without a following notice.
        static func finishedReply(in state: ThreadState) -> TranscriptItem.ID? {
            guard !state.isRunning, state.failure == nil else { return nil }
            for item in state.items.reversed() {
                switch item.content {
                case .assistant: return item.id
                // The turn's own record, left after its last words.
                case .progress, .approvals: continue
                default: return nil
                }
            }
            return nil
        }
    }
#endif
