import Foundation
import Testing

@testable import HermesKit

/// Queued messages when the link goes before the gateway's answer arrives, or the Bot's chat is
/// replaced: none goes twice, none is lost, and no file goes to a chat it wasn't uploaded to.
@MainActor
struct QueueLostAnswerTests {
    private static let ready: JSONValue = [
        "jsonrpc": "2.0", "method": "event",
        "params": ["type": "gateway.ready", "payload": ["session_authority": true, "replay_epoch": "e1"]],
    ]

    /// A chat whose link can go and come back.
    @MainActor private final class Setup {
        private(set) var gateway = ScriptedGateway()
        private var channel: JSONRPCChannel?
        private var routing: Task<Void, Never>?
        private(set) var thread: ChatThread!

        init(cached: CachedThread? = nil) {
            thread = ChatThread(contactID: "scout", cached: cached, channel: { [weak self] in self?.channel })
        }

        deinit { routing?.cancel() }

        func attach(_ snapshot: JSONValue, as id: String = "local-chat") async throws {
            gateway = ScriptedGateway()
            let channel = JSONRPCChannel(socket: gateway.socket, heartbeatInterval: .noProbe, probeAfter: .noProbe)
            await channel.start()
            try gateway.socket.deliver(QueueLostAnswerTests.ready)
            _ = try await channel.waitUntilReady()
            self.channel = channel
            let (thread, events) = (thread!, channel.events)
            routing?.cancel()
            routing = Task { @MainActor in for await event in events { thread.apply(event) } }
            thread.open(knownID: id, dialect: .canonical)
            _ = try await gateway.answer(0, method: "session.resume", result: snapshot)
            try await waitUntilOnMain(seen: { thread.seenByWait }) { thread.isAttached }
        }

        /// The link goes with whatever was asked still unanswered.
        func drop() {
            gateway.socket.close()
            thread.detach()
            channel = nil
        }

        /// A new chat takes this one's place, as `AppModel.startOver` does.
        func replaced() -> Setup {
            let next = Setup()
            next.thread.takeOver(from: thread)
            return next
        }

        /// The running reply ends, with what waits still listed.
        func endReply() async throws {
            try gateway.socket.deliver([
                "jsonrpc": "2.0", "method": "event",
                "params": [
                    "type": "message.complete", "session_id": "local-chat", "replay_epoch": "s1", "seq": 10,
                    "execution_generation": 4, "payload": ["status": "complete", "text": "Done"],
                ],
            ])
            try await waitUntilOnMain { !self.thread.state.isRunning }
        }

        var methods: [String] { gateway.socket.sentMethods }
    }

    private func snapshot(
        running: Bool, _ pending: [JSONValue] = [], ran: [String] = [], in session: String = "local-chat"
    ) -> JSONValue {
        let rows: [JSONValue] = ran.map {
            ["role": "user", "text": "Then the logs", "display_metadata": ["submission_id": .string($0)]]
        }
        return [
            "session_id": .string(session), "running": .bool(running), "execution_generation": 4,
            "display_messages": .array([["role": "user", "text": "Start"]] + rows), "pending": .array(pending),
        ]
    }

    private let waiting: JSONValue = [
        "admission_id": "adm-q1", "input_id": "q1", "text": "Then the logs", "status": "queued",
        "controls": ["steer", "replace"], "steering": false,
    ]
    private let notes = Attachment(name: "notes.txt", data: Data([4]))

    private func cached(_ held: String) throws -> CachedThread {
        var cached = CachedThread(state: ThreadState(), lastViewed: nil, unreadCount: 0)
        cached.heldMessages = try JSONDecoder().decode([QueuedMessage].self, from: Data(held.utf8))
        return cached
    }

    /// Queued behind a reply, with the answer lost: held here, though the gateway may have it.
    private func unanswered(_ setup: Setup) async throws -> String {
        try await setup.attach(snapshot(running: true))
        setup.thread.enqueue("Then the logs")
        let gateway = setup.gateway
        try await waitUntil { gateway.socket.sent.count == 2 }
        setup.drop()
        try await waitUntilOnMain { setup.thread.holdsQueue }
        return try #require(setup.thread.queue.first?.id)
    }

    // MARK: - Send Now

    @Test(arguments: [true, false]) func oneItMayHaveGoesUnderItsOwnID(running: Bool) async throws {
        let setup = Setup()
        let id = try await unanswered(setup)
        try await setup.attach(snapshot(running: running))
        setup.thread.sendNow(try #require(setup.thread.queue.first))
        let sent = try await setup.gateway.answer(1, method: "prompt.submit", result: ["status": "terminal"])
        #expect(sent["submission_id"]?.stringValue == id)
        // It had run already, so it neither waits nor shows as sent a second time.
        try await waitUntilOnMain { setup.thread.queue.isEmpty }
        #expect(!setup.thread.state.items.contains { $0.content == .user("Then the logs") })
        #expect(setup.thread.state.isRunning == running)
        #expect(!setup.methods.contains("session.steer"))
    }

    @Test func itsIDIsRememberedAcrossLaunches() async throws {
        let first = Setup()
        let id = try await unanswered(first)
        let saved = try JSONDecoder().decode(
            CachedThread.self, from: JSONEncoder().encode(first.thread.cacheEntry))
        let setup = Setup(cached: saved)
        try await setup.attach(snapshot(running: true))
        setup.thread.sendNow(try #require(setup.thread.queue.first))
        let sent = try await setup.gateway.answer(
            1, method: "prompt.submit", result: ["status": "queued", "admission_id": "adm-1"])
        #expect(sent["submission_id"]?.stringValue == id)
        try await waitUntilOnMain { setup.thread.queue.first?.admissionID == "adm-1" }
    }

    @Test func oneTheGatewayTurnedDownStillSteers() async throws {
        let setup = Setup()
        try await setup.attach(snapshot(running: true))
        setup.thread.enqueue("Then the logs")
        _ = try await setup.gateway.answer(1, method: "prompt.submit", error: (-32000, "queue_full"))
        try await waitUntilOnMain { setup.thread.holdsQueue }
        setup.thread.sendNow(try #require(setup.thread.queue.first))
        let steered = try await setup.gateway.answer(2, method: "session.steer", result: ["status": "queued"])
        #expect(steered["text"] == "Then the logs")
    }

    /// Versions before this one kept no word on whether the gateway may have a held message.
    @Test(arguments: [
        #"[{"id":"held-1","text":"Then the logs","isHeld":true}]"#,
        #"[{"id":"held-1","text":"Then the logs","isHeld":true,"submittedTo":"local-chat"}]"#,
    ]) func oneHeldByAnEarlierVersionGoesUnderItsOwnID(saved: String) async throws {
        let setup = Setup(cached: try cached(saved))
        try await setup.attach(snapshot(running: true))
        setup.thread.sendNow(try #require(setup.thread.queue.first))
        let sent = try await setup.gateway.answer(
            1, method: "prompt.submit", result: ["status": "queued", "admission_id": "adm-1"])
        #expect(sent["submission_id"] == "held-1")
    }

    @Test func filesSentNowWithNoAnswerAreKept() async throws {
        let setup = Setup(
            cached: try cached(
                #"[{"id":"held-1","text":"Look","isHeld":true,"uploaded":[{"kind":"file","path":"uploads/notes.txt"}]}]"#
            ))
        try await setup.attach(snapshot(running: false))
        setup.thread.sendNow(try #require(setup.thread.queue.first))
        let gateway = setup.gateway
        try await waitUntil { gateway.socket.sent.count == 2 }
        setup.drop()
        try await waitUntilOnMain { !setup.thread.outbox.isEmpty }
        #expect(setup.thread.outbox.first?.files.map(\.path) == ["uploads/notes.txt"])
    }

    @Test func filesAreKeptWhenTheLinkGoesAsTheyAreTakenBack() async throws {
        let setup = Setup()
        try await queueFile(setup)
        try await setup.endReply()
        setup.thread.sendNow(try #require(setup.thread.queue.first))
        let gateway = setup.gateway
        try await waitUntil { gateway.socket.sent.count == 4 }
        setup.thread.detach()
        _ = try await gateway.answer(
            3, method: "prompt.cancel", result: ["status": "terminal", "outcome": "cancelled"])
        try await waitUntilOnMain { setup.thread.holdsQueue }
        let held = try #require(setup.thread.queue.first)
        #expect(held.files.map(\.path) == ["uploads/notes.txt"])
        #expect(held.submittedTo == "local-chat")
    }

    /// The chat was replaced, or went, while the gateway was asked: its words don't turn up in
    /// whichever chat comes next.
    @Test(arguments: [true, false]) func anEditAnsweredAfterTheChatWentStaysWithThatChat(admitted: Bool) async throws {
        let setup = Setup()
        if admitted {
            try await setup.attach(snapshot(running: true, [waiting]))
        } else {
            _ = try await unanswered(setup)
            try await setup.attach(snapshot(running: true))
        }
        setup.thread.edit(try #require(setup.thread.queue.first))
        let gateway = setup.gateway
        try await waitUntil { gateway.socket.sent.count == 2 }
        #expect(setup.thread.isAtWork)
        setup.thread.detach()
        _ = try await gateway.answer(
            1, method: "prompt.cancel", result: ["status": "terminal", "outcome": "cancelled"])
        try await waitUntilOnMain { setup.thread.cancelsUnderWay == 0 }
        #expect(setup.thread.prefill == nil)
        #expect(setup.thread.queue.map(\.text) == ["Then the logs"])
        #expect(setup.thread.queue.first?.submittedTo == "local-chat")
        let next = setup.replaced()
        try await next.attach(snapshot(running: false, in: "new-chat"), as: "new-chat")
        next.thread.sendNow(try #require(next.thread.queue.first))
        try await waitUntilOnMain { next.thread.outbox.first?.outbox == .failed }
        #expect(next.methods == ["session.resume"])
    }

    // MARK: - After reconnecting

    @Test func oneThatRanMeanwhileIsNotHeldAsUnsent() async throws {
        let setup = Setup()
        let id = try await unanswered(setup)
        try await setup.attach(snapshot(running: false, ran: [id]))
        #expect(setup.thread.queue.isEmpty)
    }

    // MARK: - Edit

    @Test func editingOneItMayHaveWithdrawsItFirst() async throws {
        let setup = Setup()
        let id = try await unanswered(setup)
        try await setup.attach(snapshot(running: true))
        setup.thread.edit(try #require(setup.thread.queue.first))
        let gateway = setup.gateway
        try await waitUntil { gateway.socket.sent.count == 2 }
        // Not in the box until the gateway says it won't run.
        #expect(setup.thread.prefill == nil)
        #expect(setup.thread.queue.map(\.id) == [id])
        #expect(!setup.thread.canSendNow(setup.thread.queue[0]))
        let cancelled = try await gateway.answer(
            1, method: "prompt.cancel", result: ["status": "terminal", "outcome": "cancelled", "admission_id": ""])
        #expect(cancelled["input_id"]?.stringValue == id)
        #expect(cancelled["admission_id"] == nil)
        try await waitUntilOnMain { setup.thread.prefill == "Then the logs" }
        #expect(setup.thread.queue.isEmpty)
    }

    @Test(
        arguments: [
            ["status": "started", "outcome": .null], ["status": "terminal", "outcome": "completed"],
            ["status": "terminal", "outcome": "interrupted"],
        ] as [JSONValue]) func oneThatRanDoesNotGoBackInTheBox(receipt: JSONValue) async throws
    {
        let setup = Setup()
        _ = try await unanswered(setup)
        try await setup.attach(snapshot(running: true))
        setup.thread.edit(try #require(setup.thread.queue.first))
        _ = try await setup.gateway.answer(1, method: "prompt.cancel", result: receipt)
        try await waitUntilOnMain { setup.thread.queue.isEmpty }
        #expect(setup.thread.prefill == nil)
    }

    /// The answer to the withdrawal is lost too, or the gateway doesn't know that form of it.
    @Test(arguments: [true, false]) func aWithdrawalNotConfirmedKeepsTheMessage(dropped: Bool) async throws {
        let setup = Setup()
        let id = try await unanswered(setup)
        try await setup.attach(snapshot(running: true))
        setup.thread.edit(try #require(setup.thread.queue.first))
        if dropped {
            let gateway = setup.gateway
            try await waitUntil { gateway.socket.sent.count == 2 }
            setup.drop()
        } else {
            _ = try await setup.gateway.answer(1, method: "prompt.cancel", error: (-32602, "invalid_params"))
        }
        try await waitUntilOnMain { setup.thread.takenBack.isEmpty }
        #expect(setup.thread.queue.map(\.id) == [id])
        #expect(setup.thread.holdsQueue)
        #expect(setup.thread.prefill == nil)
        guard dropped else { return }
        // It had been cancelled, and under its own ID would never run: kept, and not sent by itself.
        try await setup.attach(snapshot(running: true))
        setup.thread.resumeQueue()
        let first = try await setup.gateway.answer(
            1, method: "prompt.submit", result: ["status": "terminal", "outcome": "cancelled"])
        #expect(first["submission_id"]?.stringValue == id)
        try await waitUntilOnMain { setup.thread.holdsQueue }
        #expect(setup.methods == ["session.resume", "prompt.submit"])
        setup.thread.edit(try #require(setup.thread.queue.first))
        try await waitUntilOnMain { setup.thread.prefill == "Then the logs" }
        #expect(setup.methods.count == 2)
        setup.thread.enqueue("Then the logs")
        let second = try await setup.gateway.answer(
            2, method: "prompt.submit", result: ["status": "queued", "admission_id": "adm-2"])
        #expect(second["text"] == "Then the logs")
        #expect(second["submission_id"]?.stringValue != id)
        try await waitUntilOnMain { setup.thread.queue.first?.admissionID == "adm-2" }
        #expect(setup.thread.queue.count == 1)
    }

    @Test func offlineItStaysUntilItCanBeWithdrawn() async throws {
        let setup = Setup()
        let id = try await unanswered(setup)
        setup.thread.edit(try #require(setup.thread.queue.first))
        try await waitUntilOnMain {
            if case .notice(let notice) = setup.thread.state.items.last?.content {
                notice.contains("Connect")
            } else {
                false
            }
        }
        #expect(setup.thread.queue.map(\.id) == [id])
        #expect(setup.thread.prefill == nil)
    }

    @Test func removingOneItMayHaveWithdrawsIt() async throws {
        let setup = Setup()
        let id = try await unanswered(setup)
        try await setup.attach(snapshot(running: true))
        setup.thread.remove(try #require(setup.thread.queue.first))
        let cancelled = try await setup.gateway.answer(
            1, method: "prompt.cancel", result: ["status": "terminal", "outcome": "cancelled"])
        #expect(cancelled["input_id"]?.stringValue == id)
        try await waitUntilOnMain { setup.thread.queue.isEmpty }
        #expect(setup.thread.prefill == nil)
    }

    /// Nothing is asked of the new chat about a message of the old one's.
    @Test func editingOneFromAnEarlierChatAsksTheNewOneNothing() async throws {
        let setup = Setup()
        _ = try await unanswered(setup)
        let next = setup.replaced()
        try await next.attach(snapshot(running: false, in: "new-chat"), as: "new-chat")
        next.thread.edit(try #require(next.thread.queue.first))
        try await waitUntilOnMain { next.thread.outbox.first?.outbox == .failed }
        #expect(next.methods == ["session.resume"])
        #expect(next.thread.prefill == nil)
        #expect(!next.thread.canRetry(next.thread.outbox[0]))
    }

    @Test func editingASendWithNoAnswerWithdrawsItFirst() async throws {
        let setup = Setup()
        try await setup.attach(snapshot(running: false))
        setup.thread.send("Check once")
        let gateway = setup.gateway
        try await waitUntil { gateway.socket.sent.count == 2 }
        setup.drop()
        try await waitUntilOnMain { setup.thread.outbox.first?.unconfirmed == true }
        try await setup.attach(snapshot(running: false))
        let item = try #require(setup.thread.outbox.first)
        setup.thread.editUnsent(item)
        let cancelled = try await setup.gateway.answer(
            1, method: "prompt.cancel", result: ["status": "terminal", "outcome": "cancelled"])
        #expect(cancelled["input_id"]?.stringValue == item.id)
        try await waitUntilOnMain { setup.thread.prefill == "Check once" }
        #expect(setup.thread.outbox.isEmpty)
    }

    /// Edit asked the gateway to take it back, and the answer never came.
    private func editUnanswered(_ setup: Setup) async throws {
        try await setup.attach(snapshot(running: true, [waiting]))
        setup.thread.edit(try #require(setup.thread.queue.first))
        let gateway = setup.gateway
        try await waitUntil { gateway.socket.sent.count == 2 }
        setup.drop()
        try await waitUntilOnMain { setup.thread.queue.count == 1 }
    }

    @Test func anEditWithNoAnswerKeepsTheWords() async throws {
        let setup = Setup()
        try await editUnanswered(setup)
        // The gateway did take it back: its list hasn't got it.
        try await setup.attach(snapshot(running: true))
        #expect(setup.thread.queue.map(\.text) == ["Then the logs"])
        #expect(setup.thread.holdsQueue)
        // Whether it was cancelled or ran isn't known, so it's still that message.
        #expect(setup.thread.queue.first?.id == "q1")
    }

    @Test func anEditWithNoAnswerOnOneThatRanHoldsNothing() async throws {
        let setup = Setup()
        try await editUnanswered(setup)
        try await setup.attach(snapshot(running: false, ran: ["q1"]))
        #expect(setup.thread.queue.isEmpty)
    }

    // MARK: - Files and a replaced chat

    /// "Read it" with a file, waiting on the gateway behind a reply.
    private func queueFile(_ setup: Setup) async throws {
        try await setup.attach(snapshot(running: true))
        async let sent = setup.thread.send("Read it", attachments: [notes])
        _ = try await setup.gateway.answer(1, method: "file.attach", result: ["ref_text": "@file:uploads/notes.txt"])
        _ = try await setup.gateway.answer(
            2, method: "prompt.submit", result: ["status": "queued", "admission_id": "adm-1"])
        #expect(await sent)
        try await waitUntilOnMain { setup.thread.queue.first?.admissionID != nil }
    }

    private enum Way: CaseIterable { case resume, sendNow }

    private func staysOut(of setup: Setup, _ way: Way) async throws {
        try await setup.attach(snapshot(running: false, in: "new-chat"), as: "new-chat")
        let held = try #require(setup.thread.queue.first)
        switch way {
        case .resume: setup.thread.resumeQueue()
        case .sendNow: setup.thread.sendNow(held)
        }
        try await waitUntilOnMain(seen: { "sent \(setup.methods)" }) {
            setup.thread.outbox.first?.outbox == .failed || setup.methods.count > 1
        }
        #expect(setup.methods == ["session.resume"])
        let kept = try #require(setup.thread.outbox.first)
        #expect(kept.files.map(\.path) == ["uploads/notes.txt"])
        #expect(!setup.thread.canRetry(kept))
    }

    @Test(arguments: [0, 1]) func filesStopTookBackStayOutOfAReplacementChat(way: Int) async throws {
        let setup = Setup()
        try await queueFile(setup)
        setup.thread.stop()
        _ = try await setup.gateway.answer(
            3, method: "prompt.cancel", result: ["status": "terminal", "outcome": "cancelled"])
        _ = try await setup.gateway.answer(4, method: "session.interrupt", result: [:])
        try await waitUntilOnMain { setup.thread.holdsQueue }
        try await staysOut(of: setup.replaced(), Way.allCases[way])
    }

    @Test(arguments: [0, 1]) func filesHeldByAnEarlierVersionStayOutOfAReplacementChat(way: Int) async throws {
        let setup = Setup(
            cached: try cached(
                #"[{"id":"held-1","text":"Read it","isHeld":true,"uploaded":[{"kind":"file","path":"uploads/notes.txt"}]}]"#
            ))
        try await setup.attach(snapshot(running: false))
        try await staysOut(of: setup.replaced(), Way.allCases[way])
    }

    @Test func wordsAloneCanGoToTheReplacementChat() async throws {
        let setup = Setup()
        try await setup.attach(snapshot(running: true, [waiting]))
        setup.thread.stop()
        _ = try await setup.gateway.answer(
            1, method: "prompt.cancel", result: ["status": "terminal", "outcome": "cancelled"])
        try await waitUntilOnMain { setup.thread.holdsQueue }
        let next = setup.replaced()
        try await next.attach(snapshot(running: false, in: "new-chat"), as: "new-chat")
        next.thread.resumeQueue()
        let sent = try await next.gateway.answer(1, method: "prompt.submit", result: ["status": "started"])
        #expect(sent["text"] == "Then the logs")
    }
}
