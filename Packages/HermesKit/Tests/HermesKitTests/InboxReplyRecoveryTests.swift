import Foundation
import Testing

@testable import HermesKit

private func event(_ type: String, _ payload: JSONValue, seq: Int? = nil) -> GatewayEvent {
    GatewayEvent(type: type, sessionID: "a1", seq: seq, payload: payload)
}

/// A reply to a result, and the link dropping under it.
@MainActor
struct InboxReplyRecoveryTests {
    private let prompt = HistoryMessage(role: "user", text: "Which first?")
    private let whole = HistoryMessage(role: "assistant", text: "Start with the one on rebuilds.")

    @Test func confirmationOnFinalAttachStopsAnUnneededRetry() async throws {
        let backend = FakeInbox()
        let (inbox, chat) = try await inDoubt(backend)
        let id = try #require(chat.undelivered.first?.id)
        chat.putBack(id)
        backend.link = NSObject()
        backend.stored += [try stored(id), whole]
        await chat.send()
        #expect(backend.submissionIDs == [id])
        #expect(chat.draft.isEmpty)
        #expect(chat.undelivered.isEmpty)
        #expect(texts(chat) == finished)
        inbox.clear()
    }

    /// An open result, read.
    private func opened(_ backend: FakeInbox) async -> (RoutineInbox, InboxChat) {
        backend.listed = ["atlas": [inboxResult("a1"), inboxResult("a2", hoursAgo: 2)]]
        backend.stored = inboxRun
        let inbox = RoutineInbox(backend: backend)
        await inbox.refresh(profiles: ["atlas"], full: true)
        let chat = inbox.open(inbox.results[0])
        await chat.load()
        return (inbox, chat)
    }

    /// The same, with a reply sent and its answer half streamed.
    private func replying(_ backend: FakeInbox) async -> (RoutineInbox, InboxChat) {
        let (inbox, chat) = await opened(backend)
        await chat.reply("Which first?")
        #expect(inbox.route(event("message.delta", ["text": "Start with the one on "])))
        return (inbox, chat)
    }

    /// The same, with the link gone while the gateway still owed its answer to the send.
    private func inDoubt(_ backend: FakeInbox) async throws -> (RoutineInbox, InboxChat) {
        let (inbox, chat) = await opened(backend)
        backend.holdsSubmit = true
        backend.submitFailure = .disconnected
        chat.draft = "Which first?"
        let sending = Task { await chat.send() }
        try await waitUntilOnMain { backend.isWaiting }
        drop(backend, inbox)
        backend.attachFailure = .disconnected
        backend.letGo()
        await sending.value
        return (inbox, chat)
    }

    private func drop(_ backend: FakeInbox, _ inbox: RoutineInbox) {
        backend.link = nil
        inbox.detach()
    }

    private func stored(_ id: String) throws -> HistoryMessage {
        let row: JSONValue = [
            "role": "user", "text": "Which first?", "display_metadata": ["submission_id": .string(id)],
        ]
        return try row.decode(HistoryMessage.self)
    }

    private func texts(_ chat: InboxChat) -> [String] {
        chat.state.items.compactMap {
            switch $0.content {
            case .user(let text), .assistant(let text): text
            default: nil
            }
        }
    }

    private let finished = ["Find new papers.", "Two papers.", "Which first?", "Start with the one on rebuilds."]
    private let half = ["Find new papers.", "Two papers.", "Which first?", "Start with the one on "]

    // MARK: - The link drops under an answer

    @Test func aReplyThatFinishedWhileTheLinkWasDownShowsWholeOnReconnect() async throws {
        let backend = FakeInbox()
        let (inbox, chat) = await replying(backend)
        drop(backend, inbox)
        #expect(texts(chat) == half)
        backend.stored += [prompt, whole]
        backend.link = NSObject()
        // The reconnect reads the Inbox in full.
        await inbox.refresh(profiles: ["atlas"], full: true)
        try await waitUntilOnMain { texts(chat).last == "Start with the one on rebuilds." }
        #expect(texts(chat) == finished)
        #expect(backend.submitted == ["Which first?"])
        #expect(chat.canReply)
    }

    @Test func aReplyStillRunningGoesOnFromWhereItWas() async throws {
        let backend = FakeInbox()
        let (inbox, chat) = await replying(backend)
        drop(backend, inbox)
        backend.link = NSObject()
        backend.running = true
        backend.lastSequence = 7
        backend.inflight = InflightTurn(user: "Which first?", assistant: "the one on rebuilds")
        backend.holdsAttach = true
        let catching = Task { await chat.catchUp() }
        try await waitUntilOnMain { backend.isWaiting }
        // One the snapshot has, and the turn's end, which came after it.
        _ = inbox.route(event("message.delta", ["text": "rebuilds"], seq: 7))
        _ = inbox.route(event("message.delta", ["text": ", then the other."], seq: 8))
        _ = inbox.route(event("message.complete", ["status": "complete"], seq: 9))
        backend.letGo()
        await catching.value
        #expect(!chat.state.isRunning)
        #expect(texts(chat).last?.hasSuffix("the one on rebuilds, then the other.") == true)
        #expect(texts(chat).filter { $0 == "Which first?" }.count == 1)
        #expect(backend.submitted.count == 1)
    }

    @Test func aTurnEndingUnderAnUnnumberedAttachIsReadAgain() async throws {
        let backend = FakeInbox()
        let (inbox, chat) = await replying(backend)
        drop(backend, inbox)
        backend.link = NSObject()
        backend.running = true
        backend.holdsAttach = true
        let catching = Task { await chat.catchUp() }
        try await waitUntilOnMain { backend.isWaiting }
        _ = inbox.route(event("message.complete", ["status": "complete"]))
        backend.running = false
        backend.stored += [prompt, whole]
        backend.letGo()
        await catching.value
        #expect(!chat.state.isRunning)
        #expect(texts(chat) == finished)
    }

    @Test func aCopyBehindWhatShowsDoesNotReplaceIt() async throws {
        let backend = FakeInbox()
        let (inbox, chat) = await replying(backend)
        drop(backend, inbox)
        backend.link = NSObject()
        // Neither your reply nor its answer is stored yet.
        await chat.catchUp()
        #expect(texts(chat) == half)
        // Your reply is, its answer isn't.
        backend.stored += [prompt]
        await chat.catchUp()
        #expect(texts(chat) == half)
        backend.stored += [whole]
        await chat.catchUp()
        #expect(texts(chat) == finished)
        #expect(backend.submitted.count == 1)
        // Caught up: nothing more is asked.
        let asked = backend.attachCount
        await chat.catchUp()
        #expect(backend.attachCount == asked)
    }

    @Test func aRunningTurnNotStoredYetKeepsYourReply() async {
        let backend = FakeInbox()
        let (inbox, chat) = await replying(backend)
        drop(backend, inbox)
        backend.link = NSObject()
        backend.running = true
        await chat.catchUp()
        #expect(chat.state.isRunning)
        #expect(texts(chat).last == "Which first?")
    }

    @Test func aFailedCatchUpKeepsWhatShowsAndTriesAgain() async {
        let backend = FakeInbox()
        let (inbox, chat) = await replying(backend)
        drop(backend, inbox)
        backend.link = NSObject()
        backend.stored += [prompt, whole]
        backend.attachFailure = .timedOut
        await chat.catchUp()
        #expect(texts(chat) == half)
        #expect(chat.reloadProblem != nil)
        await chat.catchUp()
        #expect(texts(chat) == finished)
        #expect(chat.reloadProblem == nil)
    }

    @Test func aLinkReplacedBeforeTheOldOneDropsIsNoticed() async {
        let backend = FakeInbox()
        let (_, chat) = await replying(backend)
        backend.stored += [prompt, whole]
        backend.link = NSObject()
        await chat.catchUp()
        #expect(texts(chat) == finished)
    }

    @Test func aSessionAttachedOnALinkThatWentIsNotUsed() async throws {
        let backend = FakeInbox()
        let (inbox, chat) = await opened(backend)
        backend.holdsAttach = true
        chat.draft = "Which first?"
        let sending = Task { await chat.send() }
        try await waitUntilOnMain { backend.isWaiting }
        drop(backend, inbox)
        backend.letGo()
        await sending.value
        #expect(backend.submitted.isEmpty)
        #expect(chat.sessionID == nil)
        #expect(chat.draft == "Which first?")
    }

    @Test func aQuietResultIsNotAttachedAgain() async {
        let backend = FakeInbox()
        let (inbox, chat) = await opened(backend)
        drop(backend, inbox)
        backend.link = NSObject()
        await chat.catchUp()
        #expect(backend.attachCount == 0)
    }

    @Test func aResultThatCouldNotLoadOfflineLoadsOnReconnect() async {
        let backend = FakeInbox()
        backend.listed = ["atlas": [inboxResult("a1")]]
        backend.stored = inboxRun
        backend.readFailure = .disconnected
        let chat = RoutineInbox(backend: backend).open(inboxResult("a1"))
        await chat.load()
        #expect(chat.phase != .ready)
        backend.readFailure = nil
        await chat.catchUp()
        #expect(chat.phase == .ready)
        #expect(texts(chat) == ["Find new papers.", "Two papers."])
    }

    @Test func aSlowReadDoesNotReplaceAReplySentMeanwhile() async throws {
        let backend = FakeInbox()
        let (inbox, chat) = await opened(backend)
        backend.holdsMessages = true
        let reading = Task { await chat.load() }
        try await waitUntilOnMain { backend.isWaiting }
        await chat.reply("Which first?")
        _ = inbox.route(event("message.complete", ["text": "Start with the one on rebuilds."]))
        // The gateway's copy has it all, so nothing but the read's age tells it's old.
        backend.stored += [prompt, whole]
        await chat.check()
        inbox.detach()
        backend.letGo()
        await reading.value
        #expect(texts(chat) == finished)
    }

    // MARK: - A reply the gateway never answered for

    @Test func aReplyInDoubtIsNotCalledFailedNorOfferedInTheField() async throws {
        let backend = FakeInbox()
        let (_, chat) = try await inDoubt(backend)
        #expect(chat.problem == nil)
        #expect(chat.draft.isEmpty)
        #expect(chat.undelivered.map(\.text) == ["Which first?"])
        #expect(chat.undelivered.first?.failure == nil)
    }

    @Test func itsSubmissionIDInTheRunSettlesIt() async throws {
        let backend = FakeInbox()
        let (_, chat) = try await inDoubt(backend)
        backend.link = NSObject()
        backend.stored += [try stored(backend.submissionIDs[0]), whole]
        await chat.catchUp()
        #expect(chat.undelivered.isEmpty)
        #expect(texts(chat) == finished)
        #expect(backend.submitted.count == 1)
    }

    @Test func itsSubmissionIDInTheStoredRowsSettlesItToo() async throws {
        let backend = FakeInbox()
        let (_, chat) = try await inDoubt(backend)
        backend.link = NSObject()
        backend.storedIDs = [backend.submissionIDs[0]]
        await chat.catchUp()
        #expect(chat.undelivered.isEmpty)
        #expect(backend.submitted.count == 1)
    }

    @Test func theSameWordsUnderAnotherIDDoNot() async throws {
        let backend = FakeInbox()
        let (_, chat) = try await inDoubt(backend)
        backend.link = NSObject()
        backend.stored += [try stored("someone-else"), whole]
        backend.storedIDs = ["someone-else"]
        await chat.catchUp()
        #expect(chat.undelivered.map(\.text) == ["Which first?"])
        #expect(backend.submitted.count == 1)
    }

    @Test func putBackAndSentAgainItKeepsItsID() async throws {
        let backend = FakeInbox()
        let (_, chat) = try await inDoubt(backend)
        backend.link = NSObject()
        await chat.catchUp()
        chat.putBack(chat.undelivered[0].id)
        #expect(chat.draft == "Which first?")
        await chat.send()
        #expect(backend.submissionIDs.count == 2)
        #expect(Set(backend.submissionIDs).count == 1)
        // Other words are another reply.
        backend.submitFailure = .timedOut
        backend.stored += [prompt, whole]
        await chat.check()
        await chat.reply("And after that?")
        chat.putBack(chat.undelivered[0].id)
        chat.draft = "And then?"
        await chat.send()
        #expect(Set(backend.submissionIDs).count == 3)
    }

    @Test func aRefusedReplyIsBackInTheFieldAndOutOfTheRun() async {
        let backend = FakeInbox()
        let (_, chat) = await opened(backend)
        backend.submitFailure = .rpc(code: 4009, message: "busy")
        chat.draft = "Which first?"
        await chat.send()
        #expect(chat.draft == "Which first?")
        #expect(chat.problem != nil)
        #expect(chat.undelivered.isEmpty)
        #expect(texts(chat) == ["Find new papers.", "Two papers."])
        backend.submitFailure = .rpc(code: -32603, message: "internal error")
        await chat.send()
        #expect(chat.draft.isEmpty)
        #expect(chat.undelivered.count == 1)
    }

    @Test func aRefusedReplyWaitsBesideNewerWords() async throws {
        let backend = FakeInbox()
        let (_, chat) = await opened(backend)
        backend.holdsSubmit = true
        backend.submitFailure = .rpc(code: 4009, message: "busy")
        chat.draft = "Which first?"
        let sending = Task { await chat.send() }
        try await waitUntilOnMain { backend.isWaiting }
        chat.draft = "Newer"
        backend.letGo()
        await sending.value
        #expect(chat.draft == "Newer")
        #expect(chat.undelivered.map(\.text) == ["Which first?"])
        #expect(chat.undelivered.first?.failure != nil)
    }

    // MARK: - Closing the sheet, and another sign-in

    @Test func anUnsentReplyIsThereWhenItsResultOpensAgain() async {
        let backend = FakeInbox()
        let (inbox, chat) = await opened(backend)
        chat.draft = "Half a thought"
        inbox.close()
        let other = inbox.open(inbox.results[1])
        #expect(other.draft.isEmpty)
        inbox.close()
        #expect(inbox.open(inbox.results[0]).draft == "Half a thought")
    }

    @Test func aReplyInDoubtIsLookedForWhenItsResultOpensAgain() async throws {
        let backend = FakeInbox()
        let (inbox, _) = try await inDoubt(backend)
        inbox.close()
        backend.link = NSObject()
        backend.storedIDs = [backend.submissionIDs[0]]
        let again = inbox.open(inbox.results[0])
        #expect(again.undelivered.count == 1)
        await again.load()
        #expect(again.undelivered.isEmpty)
    }

    @Test func signingOutForgetsUnsentRepliesAndSendsNothingMore() async throws {
        let backend = FakeInbox()
        let (inbox, chat) = await opened(backend)
        chat.draft = "For the first account"
        inbox.close()
        let other = inbox.open(inbox.results[1])
        other.draft = "Which first?"
        await other.load()
        backend.holdsAttach = true
        let sending = Task { await other.send() }
        try await waitUntilOnMain { backend.isWaiting }
        inbox.clear()
        backend.letGo()
        await sending.value
        await other.catchUp()
        #expect(backend.submitted.isEmpty)
        #expect(backend.attachCount == 1)
        #expect(inbox.open(inboxResult("a1")).draft.isEmpty)
        #expect(backend.detached.isEmpty)
    }

    @Test func aLateCatchUpDoesNotReachTheNextSignIn() async throws {
        let backend = FakeInbox()
        let (inbox, chat) = await replying(backend)
        drop(backend, inbox)
        backend.link = NSObject()
        backend.stored += [prompt, whole]
        backend.holdsAttach = true
        let catching = Task { await chat.catchUp() }
        try await waitUntilOnMain { backend.isWaiting }
        inbox.clear()
        backend.letGo()
        await catching.value
        #expect(texts(chat) == half)
        #expect(chat.sessionID == nil)
        #expect(inbox.chat == nil)
    }

    // MARK: - On the wire

    @Test func storedRowsGiveYourSubmissionIDs() {
        let rows: [JSONValue] = [
            ["role": "user", "content": "Hi", "display_metadata": ["submission_id": "mine"]],
            ["role": "user", "content": "Hi", "submission_id": "top-level"],
            ["role": "assistant", "content": "Hi", "display_metadata": ["submission_id": "not-yours"]],
            ["role": "user", "content": "Hi", "display_metadata": .null],
        ]
        #expect(GatewayInbox.submissionIDs(in: rows) == ["mine"])
    }

    /// The canonical protocol takes your ID; the dashboard's has none, so it isn't sent one.
    @Test(arguments: [true, false]) func aReplyCarriesItsIDWhereTheGatewayTakesOne(canonical: Bool) async throws {
        let gateway = ScriptedGateway()
        let channel = JSONRPCChannel(socket: gateway.socket, heartbeatInterval: .noProbe, probeAfter: .noProbe)
        await channel.start()
        let authority = canonical ? #""session_authority":true,"replay_epoch":"e1""# : ""
        gateway.socket.deliver(
            #"{"jsonrpc":"2.0","method":"event","params":{"type":"gateway.ready","payload":{\#(authority)}}}"#)
        _ = try await channel.waitUntilReady()
        let inbox = GatewayInbox(channel: { channel }, auth: { nil })
        let sending = Task { try await inbox.submit("Hi", sessionID: "a1", submissionID: "mine") }
        let params = try await gateway.answer(0, method: "prompt.submit", result: ["status": "queued"])
        _ = try await sending.value
        #expect(params["submission_id"]?.stringValue == (canonical ? "mine" : nil))
        #expect(inbox.connection === channel)
    }
}
