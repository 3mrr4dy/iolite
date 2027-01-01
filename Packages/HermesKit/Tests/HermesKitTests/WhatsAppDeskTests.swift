import Foundation
import Synchronization
import Testing

@testable import HermesKit

/// The WhatsApp Bot's status against made-up answers in the plugin's shape.
@MainActor
struct WhatsAppDeskTests {
    nonisolated static let answer = """
        {"ok":true,"version":1,"checked_at":"2026-12-31T10:00:00Z","window_hours":24,\
        "configured":{"assistant":true,"owner_bridge":true},"bridge":"ready",\
        "outcomes":{"total":9,"processing":0,"queued":1,"sent":5,"failed":0,"unknown":3,\
        "last_change_at":"2026-12-31T09:58:00Z"},\
        "queue":{"total":4,"waiting":2,"running":1,"retry_wait":0,"lease_expired":1,"fenced":1,\
        "oldest_received_at":"2026-12-31T09:57:00Z"}}
        """
    nonisolated static let plugins = #"[{"name":"other"},{"name":"whatsapp-desk","has_api":true}]"#

    private final class Link {
        var channel: JSONRPCChannel? = Link.connect()
        static func connect() -> JSONRPCChannel { JSONRPCChannel(socket: FakeSocket()) }
    }

    private func make(_ reply: @escaping ScriptedHTTP.Handler) -> (WhatsAppDesk, ScriptedHTTP, Link) {
        let http = ScriptedHTTP(reply)
        let auth = AuthSession(
            gateway: testGateway,
            tokens: TokenSet(
                accessToken: "a0", refreshToken: "r0", expiresAt: .now.addingTimeInterval(3600), provider: "nous",
                userID: "u1"),
            store: MemoryTokenStore(), http: http)
        let link = Link()
        return (WhatsAppDesk(auth: { auth }, channel: { link.channel }), http, link)
    }

    private func read(_ text: String) -> WhatsAppStatus? {
        if case .status(let status) = WhatsAppStatus.read(Data(text.utf8)) { status } else { nil }
    }

    @Test func readsTheAgreedAnswer() throws {
        let status = try #require(read(Self.answer))
        #expect(status.worker == .ready)
        #expect(status.outcomes?.sent == 5)
        #expect(status.queue?.leaseExpired == 1)
        #expect(status.queue?.oldestReceived == status.checkedAt.addingTimeInterval(-180))
    }

    @Test func keepsWhatCouldNotBeReadApartFromNothing() throws {
        let queue = try #require(Self.answer.range(of: #"{"total":4.*?\}"#, options: .regularExpression))
        let status = try #require(read(Self.answer.replacingCharacters(in: queue, with: "null")))
        #expect(status.queue == nil)
        #expect(status.outcomes != nil)
    }

    /// The same answer with what a newer plugin adds.
    private func newer(
        reception: String = #"{"sender":"on","owner":"on"}"#,
        unconfirmed: String = #"{"total":6,"undated":0,"oldest_at":"2026-12-26T10:00:00Z"}"#
    ) -> String {
        Self.answer.dropLast() + #","reception":\#(reception),"unconfirmed":\#(unconfirmed)}"#
    }

    @Test func keepsAnOlderPluginsSilenceApartFromOnAndUnreadable() throws {
        let old = try #require(read(Self.answer))
        #expect(old.reception == nil)
        #expect(old.confirmations == .notReported)
        let new = try #require(read(newer()))
        #expect(new.reception == .init(sender: .on, owner: .on))
        let oldest = new.checkedAt.addingTimeInterval(-5 * 86_400)
        #expect(new.confirmations == .read(.init(total: 6, undated: 0, oldest: oldest)))
        let partly = try #require(
            read(newer(reception: #"{"sender":"unreadable","owner":"off"}"#, unconfirmed: "null")))
        #expect(partly.reception == .init(sender: .unreadable, owner: .off))
        #expect(partly.confirmations == .unreadable)
    }

    @Test(arguments: [(0, 0), (6, 1), (6, 6)])
    func hasNoOldestTimeForNoneOrWithOneUndated(_ total: Int, _ undated: Int) throws {
        let status = try #require(
            read(newer(unconfirmed: #"{"total":\#(total),"undated":\#(undated),"oldest_at":null}"#)))
        #expect(status.confirmations == .read(.init(total: total, undated: undated, oldest: nil)))
    }

    @Test(arguments: [
        #"{"total":1,"undated":2,"oldest_at":null}"#,
        #"{"total":6,"undated":1,"oldest_at":"2026-12-26T10:00:00Z"}"#,
        #"{"total":0,"undated":0,"oldest_at":"2026-12-26T10:00:00Z"}"#,
        #"{"total":6,"undated":0,"oldest_at":null}"#,
        #"{"total":6,"undated":1}"#,
        #"{"total":6,"undated":0,"oldest_at":"yesterday"}"#,
        #"{"total":-1,"undated":0,"oldest_at":null}"#,
    ])
    func refusesConfirmationsThatContradictThemselves(_ unconfirmed: String) {
        #expect(read(newer(unconfirmed: unconfirmed)) == nil)
    }

    @Test(arguments: ["null", #"{"sender":"on"}"#, #"{"sender":"yes","owner":"on"}"#, #"{"sender":true,"owner":"on"}"#])
    func refusesSettingsItDoesNotKnow(_ reception: String) {
        #expect(read(newer(reception: reception)) == nil)
    }

    @Test(arguments: [
        (#""version":1"#, #""version":2"#),
        (#""window_hours":24"#, #""window_hours":1"#),
        (#""bridge":"ready""#, #""bridge":"online""#),
        (#""queue":"#, #""line":"#),
        (#""waiting":2"#, #""waiting":-2"#),
        (#""sent":5"#, #""sent":6"#),
        (#""sent":5"#, #""sent":true"#),
        (#""fenced":1"#, #""fenced":5"#),
        (#","oldest_received_at":"2026-12-31T09:57:00Z""#, ""),
        ("2026-12-31T10:00:00Z", "today"),
    ])
    func refusesAnotherAnswerRatherThanGuess(_ part: String, _ other: String) {
        #expect(Self.answer.contains(part))
        #expect(read(Self.answer.replacingOccurrences(of: part, with: other)) == nil)
    }

    @Test func learnsItIsThereFromThePluginListOnceAConnection() async {
        let (desk, http, link) = make { _ in (200, Self.plugins) }
        #expect(!desk.isAvailable)
        await desk.check()
        await desk.check()
        #expect(desk.isAvailable)
        #expect(http.requests.map { $0.url?.path() } == ["/api/dashboard/plugins"])
        #expect(http.requests.first?.url?.query() == "profile=whatsapp")
        link.channel = Link.connect()
        await desk.check()
        #expect(http.requests.count == 2)
    }

    @Test(arguments: [#"[{"name":"whatsapp-desk","has_api":false},{"name":"other","has_api":true}]"#, "[]", "{}"])
    func isNotThereWithoutThePlugin(_ plugins: String) async {
        let (desk, _, _) = make { _ in (200, plugins) }
        await desk.check()
        #expect(!desk.isAvailable)
    }

    @Test func goesOnceThePluginIsTurnedOffButNotForAnError() async {
        let reply = Mutex((200, Self.plugins))
        let (desk, _, link) = make { _ in reply.withLock { $0 } }
        await desk.check()
        reply.withLock { $0 = (503, "") }
        link.channel = Link.connect()
        await desk.check()
        #expect(desk.isAvailable)
        reply.withLock { $0 = (200, "[]") }
        await desk.check()
        #expect(!desk.isAvailable)
    }

    @Test func onlyReadsTheStatusRoute() async {
        let (desk, http, _) = make { _ in (200, Self.answer) }
        await desk.refresh()
        #expect(desk.reading?.status.worker == .ready)
        #expect(desk.failure == nil)
        #expect(http.requests.map(\.httpMethod) == ["GET"])
        #expect(
            http.requests.first?.url?.absoluteString.hasSuffix("/api/plugins/whatsapp-desk/status?profile=whatsapp")
                == true)
    }

    @Test(arguments: [
        (200, #"{"ok":false,"error":"busy"}"#, "Wait a minute"),
        (429, #"{"ok":false,"error":"busy"}"#, "Wait a minute"),
        (200, #"{"ok":false,"error":"profile_only"}"#, "own profile"),
        (200, #"{"ok":false}"#, "couldn't read"),
        (404, #"{"ok":false,"error":"unavailable"}"#, "couldn't read"),
        (404, #"{"detail":"Not Found"}"#, "isn't on"),
        (502, #"{"detail":"host"}"#, "didn't come back"),
        (200, #""hello""#, "can't read"),
        (200, "null", "can't read"),
    ])
    func aFailureReplacesTheOldNumbersAndSaysWhatToDo(_ status: Int, _ body: String, _ words: String) async {
        let reply = Mutex((200, Self.answer))
        let (desk, _, _) = make { _ in reply.withLock { $0 } }
        await desk.refresh()
        #expect(desk.reading != nil)
        reply.withLock { $0 = (status, body) }
        await desk.refresh()
        #expect(desk.reading == nil)
        #expect(desk.failure?.contains(words) == true)
        reply.withLock { $0 = (200, Self.answer) }
        await desk.refresh()
        #expect(desk.reading != nil)
        #expect(desk.failure == nil)
    }

    @Test func anAnswerAfterThePageClosedIsDropped() async {
        let (asked, ask) = AsyncStream.makeStream(of: Void.self)
        let (answered, answer) = AsyncStream.makeStream(of: Void.self)
        let (desk, _, _) = make { _ in
            ask.yield()
            for await _ in answered { break }
            return (200, Self.answer)
        }
        let reading = Task { await desk.refresh() }
        for await _ in asked { break }
        #expect(desk.isReading)
        desk.clear()
        answer.yield()
        await reading.value
        #expect(desk.reading == nil)
        #expect(desk.failure == nil)
        #expect(!desk.isReading)
    }

    @Test func theNumbersAreOldAfterFiveMinutes() async throws {
        let (desk, _, _) = make { _ in (200, Self.answer) }
        await desk.refresh()
        let reading = try #require(desk.reading)
        #expect(!reading.isOld(at: reading.at.addingTimeInterval(299)))
        #expect(reading.isOld(at: reading.at.addingTimeInterval(300)))
    }

    @Test func isOnlyForTheWhatsAppBot() {
        let model = AppModel(
            tokenStore: MemoryTokenStore(), http: ScriptedHTTP { _ in (200, "{}") },
            defaults: UserDefaults(suiteName: UUID().uuidString)!,
            cache: OfflineCache(directory: .temporaryDirectory.appending(path: UUID().uuidString)))
        func bot(_ id: String, _ profile: String?, kind: Contact.Kind = .agent) -> Contact {
            Contact(id: id, name: id, kind: kind, details: profile.map { AgentDetails(profile: $0) })
        }
        let desk = model.whatsAppDesk(for: bot("whatsapp", nil))
        #expect(desk != nil)
        #expect(model.whatsAppDesk(for: bot("renamed", "whatsapp")) === desk)
        for other in [
            bot("atlas", nil), bot("whatsapp", "atlas"), bot("whatsapp", nil, kind: .room(memberIDs: [])),
        ] {
            #expect(model.whatsAppDesk(for: other) == nil)
        }
        // Another sign-in starts with nothing of this one's.
        model.leave(forgetting: false)
        #expect(model.whatsAppDesk(for: bot("whatsapp", nil)) !== desk)
    }
}
