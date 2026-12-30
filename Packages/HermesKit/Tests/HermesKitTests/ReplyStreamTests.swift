import Observation
import Synchronization
import Testing

@testable import HermesKit

/// A session's words are told in lots, apart from the chat's state.
@MainActor struct ReplyStreamTests {
    private func event(_ type: String, _ text: String? = nil) -> GatewayEvent {
        let payload: JSONValue = text.map { JSONValue.object(["text": .string($0)]) } ?? [:]
        return GatewayEvent(type: type, sessionID: nil, seq: nil, payload: payload)
    }

    @Test func aBotsReplyTellsNothing() {
        let thread = ChatThread(contactID: "scout", channel: { nil })
        thread.apply(event("message.start"))
        thread.apply(event("message.delta", "Hello there."))
        #expect(!thread.streaming.wroteThisTurn)
    }

    /// Nothing draws the words of the reasoning, so more of them mustn't redraw the conversation.
    @Test func moreReasoningIsKeptWithoutTellingTheConversation() {
        let thread = ChatThread(contactID: "scout", channel: { nil })
        thread.apply(event("message.start"))
        thread.apply(event("reasoning.delta", "First"))
        let told = Mutex(0)
        withObservationTracking {
            _ = thread.state
        } onChange: {
            told.withLock { $0 += 1 }
        }
        thread.apply(event("reasoning.delta", ", the logs."))
        #expect(thread.state.live.thought == "First, the logs.")
        #expect(told.withLock { $0 } == 0)
        thread.apply(event("tool.start"))
        #expect(told.withLock { $0 } == 1)
    }

    @Test func aTurnThatStreamedSaysSoUntilTheNext() {
        let stream = ReplyStream()
        stream.wrote(5)
        stream.stretchEnded()
        #expect(stream.wroteThisTurn)
        stream.turnStarted()
        #expect(!stream.wroteThisTurn)
    }

    @Test func longAnswersAreToldLessOften() {
        #expect(ReplyStream.pause(length: 100) < ReplyStream.pause(length: 5_000))
        #expect(ReplyStream.pause(length: 5_000) < ReplyStream.pause(length: 20_000))
    }
}
