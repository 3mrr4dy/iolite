import Foundation
import Testing

@testable import HermesKit

/// An Inbox backend that answers from memory, and can refuse a mark.
@MainActor
final class FakeInbox: InboxBackend {
    var listed: [String: [InboxResult]] = [:]
    var refusesMarks = false
    var marks: [(String, Bool)] = []
    /// Holds the next `list` until `release`, so a second read can queue behind the first.
    var holdNext = false
    private var held: CheckedContinuation<Void, Never>?
    var isHeld: Bool { held != nil }

    func list(profile: String) async throws -> [InboxResult]? {
        if holdNext {
            holdNext = false
            await withCheckedContinuation { held = $0 }
        }
        return listed[profile]
    }

    func release() {
        held?.resume()
        held = nil
    }

    func mark(_ result: InboxResult, read: Bool) async throws {
        marks.append((result.id, read))
        if refusesMarks { throw GatewayError.timedOut }
    }

    /// What the run's session holds, and the turn running in it.
    var stored: [HistoryMessage] = []
    var running = false
    var inflight: InflightTurn?
    /// The newest event the snapshot holds.
    var lastSequence: Int?
    var submitted: [String] = []
    var submissionIDs: [String] = []
    var detached: [String] = []
    /// Your messages' IDs in the stored copy, and whether an attach's copy has them too.
    var storedIDs: Set<String> = []
    var history: [HistoryMessage]?
    var readFailure: GatewayError?
    /// The link: a new one each time it's back.
    var link: NSObject? = NSObject()
    var connection: AnyObject? { link }
    var attachCount = 0
    /// Holds the next `attach`, `submit` or `messages` until `letGo`.
    var holdsAttach = false
    var holdsSubmit = false
    var holdsMessages = false
    private var waiting: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { waiting != nil }
    /// What the next `attach` or `submit` fails with.
    var attachFailure: GatewayError?
    var submitFailure: GatewayError?

    func letGo() {
        waiting?.resume()
        waiting = nil
    }

    func messages(of result: InboxResult) async throws -> [HistoryMessage] {
        // Read before the wait: an answer that took its time is as old as its question.
        let read = stored
        if holdsMessages {
            holdsMessages = false
            await withCheckedContinuation { waiting = $0 }
        }
        return read
    }

    func attach(_ result: InboxResult) async throws -> BotChat.Opened {
        attachCount += 1
        let opened = BotChat.Opened(
            sessionID: result.sessionID, history: history ?? stored, running: running, historyOmitted: false,
            inflight: inflight, lastSequence: lastSequence)
        if holdsAttach {
            holdsAttach = false
            await withCheckedContinuation { waiting = $0 }
        }
        if let failure = attachFailure {
            attachFailure = nil
            throw failure
        }
        return opened
    }

    func storedRun(of result: InboxResult) async throws -> (history: [HistoryMessage], submissionIDs: Set<String>) {
        if let readFailure { throw readFailure }
        let ids = storedIDs
        return (try await messages(of: result), ids)
    }

    func submit(_ text: String, sessionID: String) async throws -> String? { nil }

    func submit(_ text: String, sessionID: String, submissionID: String) async throws -> String? {
        submitted.append(text)
        submissionIDs.append(submissionID)
        if holdsSubmit {
            holdsSubmit = false
            await withCheckedContinuation { waiting = $0 }
        }
        if let failure = submitFailure {
            submitFailure = nil
            throw failure
        }
        return nil
    }

    func detach(sessionID: String) async { detached.append(sessionID) }
}

let inboxRun = [
    HistoryMessage(role: "user", text: "Find new papers."), HistoryMessage(role: "assistant", text: "Two papers."),
]

func inboxResult(_ session: String, profile: String = "atlas", hoursAgo: Double = 1, unread: Bool = false)
    -> InboxResult
{
    InboxResult(
        profile: profile, sessionID: session, routineID: "papers", routineName: "Papers",
        delivered: Date(timeIntervalSince1970: 1_800_000_000 - hoursAgo * 3600), preview: "Two **papers**.",
        unread: unread)
}

@MainActor
struct RoutineInboxTests {
    @Test func readsAnInboxListItem() throws {
        let row: JSONValue = [
            "session_id": "local-1", "job_id": "abc", "job_name": "Morning brief", "delivered_at": 1_800_000_000,
            "preview": "All **quiet**.", "unread": true, "running": false,
        ]
        let item = try #require(InboxResult(row: row, profile: "atlas"))
        #expect(item.id == "atlas/local-1")
        #expect(item.routineName == "Morning brief")
        #expect(item.unread)
        #expect(item.line == "All quiet.")
        #expect(InboxResult(row: ["job_id": "abc"], profile: "atlas") == nil)
    }

    @Test func listsEveryBotNewestFirstAndHidesWithoutTheMethod() async {
        let backend = FakeInbox()
        backend.listed = [
            "atlas": [inboxResult("a1", hoursAgo: 5)],
            "ops": [inboxResult("o1", profile: "ops", hoursAgo: 1, unread: true)],
        ]
        let inbox = RoutineInbox(backend: backend)
        // "tutor" answers nothing: a gateway without `inbox.list`.
        await inbox.refresh(profiles: ["atlas", "ops", "tutor"], full: true)
        #expect(inbox.results.map(\.sessionID) == ["o1", "a1"])
        #expect(inbox.profiles == ["atlas", "ops"])
        #expect(inbox.unreadCount == 1)
        #expect(inbox.isAvailable)

        let older = RoutineInbox(backend: FakeInbox())
        await older.refresh(profiles: ["atlas"], full: true)
        #expect(!older.isAvailable)
    }

    @Test func aFullReadDropsABotThatLeftTheList() async {
        let backend = FakeInbox()
        backend.listed = [
            "atlas": [inboxResult("a1", hoursAgo: 5)],
            "ops": [inboxResult("o1", profile: "ops", hoursAgo: 1, unread: true)],
            "tutor": [inboxResult("t1", profile: "tutor", hoursAgo: 2, unread: true)],
        ]
        let inbox = RoutineInbox(backend: backend)
        await inbox.refresh(profiles: ["atlas", "ops", "tutor"], full: true)
        #expect(inbox.unreadCount == 2)
        // The Bot left the roster: the next full read no longer asks for it.
        await inbox.refresh(profiles: ["atlas", "ops"], full: true)
        #expect(inbox.results.map(\.sessionID) == ["o1", "a1"])
        #expect(inbox.profiles == ["atlas", "ops"])
        #expect(inbox.unreadCount == 1)
    }

    @Test func aPartialReadQueuedDuringAFullReadStillDropsARemovedBot() async throws {
        let backend = FakeInbox()
        backend.listed = [
            "atlas": [inboxResult("a1", hoursAgo: 5)],
            "ops": [inboxResult("o1", profile: "ops", hoursAgo: 1, unread: true)],
            "tutor": [inboxResult("t1", profile: "tutor", hoursAgo: 2, unread: true)],
        ]
        let inbox = RoutineInbox(backend: backend)
        await inbox.refresh(profiles: ["atlas", "ops", "tutor"], full: true)
        backend.holdNext = true
        let full = Task { await inbox.refresh(profiles: ["atlas", "ops"], full: true) }
        try await waitUntilOnMain { backend.isHeld }
        let partial = Task { await inbox.refresh(profiles: ["ops"], full: false) }
        try await waitUntilOnMain { inbox.isReading }
        backend.release()
        await full.value
        await partial.value
        #expect(inbox.results.map(\.sessionID) == ["o1", "a1"])
        #expect(inbox.profiles == ["atlas", "ops"])
        #expect(inbox.unreadCount == 1)
    }

    @Test func readingOneBotKeepsTheOthersResults() async {
        let backend = FakeInbox()
        backend.listed = [
            "atlas": [inboxResult("a1", hoursAgo: 5)],
            "ops": [inboxResult("o1", profile: "ops", hoursAgo: 1, unread: true)],
        ]
        let inbox = RoutineInbox(backend: backend)
        await inbox.refresh(profiles: ["atlas", "ops"], full: true)
        backend.listed["ops"] = [inboxResult("o2", profile: "ops", hoursAgo: 0, unread: true)]
        await inbox.refresh(profiles: ["ops"], full: false)
        #expect(inbox.results.map(\.sessionID) == ["o2", "a1"])
        #expect(inbox.profiles == ["atlas", "ops"])
        #expect(inbox.unreadCount == 1)
    }

    @Test func announcesOnlyResultsAfterTheFirstRead() async {
        let backend = FakeInbox()
        backend.listed = ["atlas": [inboxResult("a1", unread: true)]]
        let inbox = RoutineInbox(backend: backend)
        var announced: [String] = []
        inbox.announce = { announced.append($0.sessionID) }
        await inbox.refresh(profiles: ["atlas"], full: true)
        #expect(announced.isEmpty)
        backend.listed["atlas"] = [inboxResult("a2", hoursAgo: 0, unread: true), inboxResult("a1", unread: true)]
        await inbox.refresh(profiles: ["atlas"], full: true)
        #expect(announced == ["a2"])
    }

    @Test func markingReadRollsBackWhenRefused() async throws {
        let backend = FakeInbox()
        backend.listed = ["atlas": [inboxResult("a1", unread: true)]]
        backend.refusesMarks = true
        let inbox = RoutineInbox(backend: backend)
        await inbox.refresh(profiles: ["atlas"], full: true)
        inbox.mark(inbox.results[0])
        #expect(inbox.unreadCount == 0)
        try await waitUntilOnMain { inbox.unreadCount == 1 }
        #expect(backend.marks.map { $0.1 } == [true])
    }

    @Test func aMarkWinsOverAListReadBeforeIt() async throws {
        let backend = FakeInbox()
        backend.listed = ["atlas": [inboxResult("a1", unread: true)]]
        let inbox = RoutineInbox(backend: backend)
        await inbox.refresh(profiles: ["atlas"], full: true)
        inbox.mark(inbox.results[0])
        // The gateway's list still says unread: the mark hasn't reached it.
        await inbox.refresh(profiles: ["atlas"], full: true)
        #expect(inbox.unreadCount == 0)
    }

    @Test func inboxIsADeliveryChoice() {
        #expect(RoutineDelivery(deliver: "inbox", profile: "atlas") == .inbox)
        #expect(RoutineDelivery.inbox.value(profile: "atlas") == "inbox")
        #expect(RoutineDelivery.places("inbox,telegram", profile: "atlas") == "the Inbox and Telegram")
    }

    @Test func deliveryTargetsKeepOnlyMessagingApps() {
        let answer: JSONValue = [
            "targets": [
                ["id": "local", "name": "Local (save only)", "home_target_set": true],
                ["id": "telegram", "name": "Telegram", "home_target_set": true],
                ["id": "discord", "name": "Discord", "home_target_set": false],
                ["id": "bot-chat:atlas", "name": "Bot Chat (atlas)", "home_target_set": true],
            ]
        ]
        let apps = DeliveryTarget.apps(answer)
        #expect(apps.map(\.id) == ["telegram", "discord"])
        #expect(apps.map(\.hasHome) == [true, false])
    }
}

/// A local restart between writing a reply and seeing the gateway's receipt.
@MainActor
struct InboxReplyPersistenceTests {
    private let prompt = HistoryMessage(role: "user", text: "Which first?")

    private func store(_ directory: URL, host: String = "one") throws -> Drafts {
        let drafts = Drafts(directory: directory)
        drafts.load(for: try GatewayAddress(parsing: "https://\(host).example.com"))
        return drafts
    }

    @Test func unfinishedRepliesArePrivateToOneServerProfileAndResult() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let backend = FakeInbox()
        let drafts = try store(folder)
        let inbox = RoutineInbox(backend: backend)
        inbox.drafts = drafts
        let old = inbox.open(inboxResult("a1"))
        old.draft = "Follow up"
        inbox.close()
        inbox.clear()
        old.draft = "Late change"
        drafts.save()
        let back = try store(folder)
        let reopened = RoutineInbox(backend: backend)
        reopened.drafts = back
        #expect(reopened.open(inboxResult("a1", profile: "other")).draft.isEmpty)
        #expect(reopened.open(inboxResult("a2")).draft.isEmpty)
        #expect(reopened.open(inboxResult("a1")).draft == "Follow up")
        #expect(try store(folder, host: "two").words(for: "atlas/a1").text.isEmpty)
        back.clear()
        #expect(try store(folder).words(for: "atlas/a1").text.isEmpty)
        #expect(backend.submitted.isEmpty)
    }

    @Test func relaunchDuringSubmitLooksUpItsIDWithoutSendingAgain() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let backend = FakeInbox()
        let drafts = try store(folder)
        let chat = InboxChat(result: inboxResult("a1"), backend: backend, storage: drafts)
        await chat.load()
        backend.holdsSubmit = true
        chat.draft = "Which first?"
        let sending = Task { await chat.send() }
        try await waitUntilOnMain { backend.isWaiting }
        let copy = try store(folder)
        chat.abandon()
        backend.letGo()
        await sending.value
        let id = try #require(backend.submissionIDs.first)
        let back = InboxChat(result: inboxResult("a1"), backend: backend, storage: copy)
        #expect(back.undelivered.map(\.id) == [id])
        #expect(back.draft.isEmpty)
        backend.storedIDs = ["another"]
        backend.stored = inboxRun + [prompt]
        await back.load()
        #expect(back.undelivered.map(\.id) == [id])
        back.draft = "New work"
        backend.storedIDs = [id]
        await back.load()
        back.close()
        let saved = try store(folder).words(for: "atlas/a1")
        #expect(saved.undelivered.isEmpty)
        #expect(saved.text == "New work")
        #expect(backend.submissionIDs == [id])
    }

    @Test func puttingBackThenRelaunchingKeepsTheSubmissionID() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let backend = FakeInbox()
        let drafts = try store(folder)
        let chat = InboxChat(result: inboxResult("a1"), backend: backend, storage: drafts)
        await chat.load()
        backend.submitFailure = .disconnected
        chat.draft = "Which first?"
        await chat.send()
        let id = try #require(chat.undelivered.first?.id)
        chat.putBack(id)
        chat.close()
        let copy = try store(folder)
        let back = InboxChat(result: inboxResult("a1"), backend: backend, storage: copy)
        await back.load()
        #expect(back.draft == "Which first?")
        await back.send()
        #expect(backend.submissionIDs == [id, id])
        #expect(try store(folder).words(for: "atlas/a1") == Drafts.InboxWords())
    }

    @Test func aRenamedOrDeletedBotLeavesNothingForOneTakingItsName() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let drafts = try store(folder)
        let inbox = RoutineInbox(backend: FakeInbox())
        inbox.drafts = drafts
        let chat = inbox.open(inboxResult("a1"))
        chat.draft = "A note for Atlas"
        inbox.retire("atlas", movingTo: "maps")
        chat.draft = "Old view"
        #expect(inbox.open(inboxResult("a1")).draft.isEmpty)
        #expect(inbox.open(inboxResult("a1", profile: "maps")).draft == "A note for Atlas")
        inbox.retire("maps")
        #expect(try store(folder).words(for: "maps/a1").text.isEmpty)
    }

    @Test func aReplyStaysInTheBoxIfItsReceiptCannotBeKept() async throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("occupied".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let backend = FakeInbox()
        let drafts = try store(file)
        let chat = InboxChat(result: inboxResult("a1"), backend: backend, storage: drafts)
        await chat.load()
        chat.draft = "Check this"
        await chat.send()
        #expect(backend.submitted.isEmpty)
        #expect(chat.draft == "Check this")
        #expect(chat.problem != nil)
        #expect(!chat.isSending)
    }
}
