import Foundation
import Testing

@testable import HermesKit
@testable import UsualUI

/// What a Bot's capsule on iPhone says, from the moment you send until the reply ends.
struct BotActivityCapsuleTests {
    private func event(_ type: String, _ payload: JSONValue) -> GatewayEvent {
        GatewayEvent(type: type, sessionID: "s1", seq: nil, payload: payload)
    }

    private func running(_ events: (String, JSONValue)...) -> ThreadState {
        var state = ThreadState()
        state.sendLocally("Hi")
        for (type, payload) in events { state.apply(event(type, payload)) }
        return state
    }

    private func capsule(
        _ state: ThreadState, besideAnswer: Bool = false, stopping: Bool = false, offline: Bool = false
    ) -> SessionProgress? {
        SessionProgress.capsule(in: state, besideAnswer: besideAnswer, isStopping: stopping, isOffline: offline)
    }

    @Test func itThinksThenActsThenReviews() {
        #expect(capsule(running()) == .thinking)
        #expect(capsule(running())?.phase == .thinking)

        let start = (
            "tool.start", ["tool_id": "t1", "name": "vision_analyze", "context": "/private/tmp/a.png"] as JSONValue
        )
        let looking = capsule(running(start))
        #expect(looking?.text == "Looking at an image…")
        #expect(looking?.phase == .acting)

        let done = capsule(running(start, ("tool.complete", ["tool_id": "t1", "name": "vision_analyze"])))
        #expect(done?.text == "Reviewing results…")
        #expect(done?.phase == .thinking)
    }

    /// The words being written show the Bot is at work. Only what they can't say stays beside them.
    @Test func itLeavesTheAnswerAloneUnlessThereIsMoreToSay() {
        #expect(capsule(running(), besideAnswer: true) == nil)
        #expect(capsule(running(), besideAnswer: true, stopping: true)?.phase == .stopping)
        #expect(capsule(running(), besideAnswer: true, offline: true)?.phase == .offline)
    }

    /// The name already says the link is down, so this doesn't say the same.
    @Test func offlineComesFirstAndNothingMoves() {
        let offline = capsule(running(), stopping: true, offline: true)
        #expect(offline?.text == "Waiting to reconnect…")
        #expect(offline?.isStill == true)
    }

    /// Three dots move in the place of the words' "…". VoiceOver still reads the whole.
    @Test func theDotsStandForTheEllipsis() {
        #expect(SessionProgress.thinking.stem == "Thinking")
        #expect(SessionProgress(text: "Done").stem == "Done")
    }
}
