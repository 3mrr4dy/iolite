import Foundation
import Testing

@testable import HermesKit
@testable import UsualUI

/// What a Bot's capsule on iPhone tells, from the moment you send until the reply ends.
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

    private func work(
        _ state: ThreadState, besideAnswer: Bool = false, stopping: Bool = false, offline: Bool = false
    ) -> BotWork? {
        BotWork(in: state, besideAnswer: besideAnswer, isStopping: stopping, isOffline: offline)
    }

    private static let start: (String, JSONValue) = (
        "tool.start", ["tool_id": "t1", "name": "vision_analyze", "context": "/private/tmp/a.png"]
    )

    /// It only says the Bot is at work, before, during and after a tool.
    @Test func itStaysTheSameWhateverTheBotDoes() {
        let done: (String, JSONValue) = ("tool.complete", ["tool_id": "t1", "name": "vision_analyze"])
        #expect(work(running()) == .working)
        #expect(work(running(Self.start)) == .working)
        #expect(work(running(Self.start, done)) == .working)
        #expect(BotWork.working.words == nil)
        #expect(BotWork.working.spoken(by: "Io") == "Io is working")
    }

    /// The words being written show the Bot is at work. Only what they can't say stays beside them.
    @Test func itLeavesTheAnswerAloneUnlessThereIsMoreToSay() {
        #expect(work(running(), besideAnswer: true) == nil)
        #expect(work(running(Self.start), besideAnswer: true) == .working)
        #expect(work(running(), besideAnswer: true, stopping: true) == .stopping)
        #expect(work(running(), besideAnswer: true, offline: true) == .offline)
    }

    /// The name already says the link is down, so this doesn't say the same.
    @Test func offlineComesBeforeStopping() {
        #expect(work(running(), stopping: true) == .stopping)
        #expect(work(running(), stopping: true, offline: true) == .offline)
        #expect(BotWork.offline.spoken(by: "Io") == "Io, Waiting to reconnect…")
    }
}

/// The face's loop while a Bot works.
struct FaceGesturesTests {
    private static let tracks: [(FaceGestures.Track, Double)] = [
        (FaceGestures.gazeX, 0), (FaceGestures.gazeY, 0), (FaceGestures.tilt, 0), (FaceGestures.nod, 0),
        (FaceGestures.eyes, 1),
    ]

    @Test(arguments: tracks)
    func itStartsAndEndsAtRestSoTheLoopHasNoSeam(track: FaceGestures.Track, rest: Double) {
        #expect(track.times.first == 0 && track.times.last == 1)
        #expect(track.values.first == rest && track.values.last == rest)
        // Core Animation drops an animation whose times go back.
        #expect(zip(track.times, track.times.dropFirst()).allSatisfy { $0 < $1 })
        #expect(track.times.count == track.values.count)
    }

    @Test func itBlinksThreeTimesUnevenly() {
        let blinks = zip(FaceGestures.eyes.times, FaceGestures.eyes.values).filter { $0.1 < 0.5 }.map(\.0)
        #expect(blinks.count == 3)
        #expect(abs((blinks[1] - blinks[0]) - (blinks[2] - blinks[1])) > 0.1)
    }
}
