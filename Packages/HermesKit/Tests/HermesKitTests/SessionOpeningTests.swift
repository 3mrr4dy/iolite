import Foundation
import Observation
import Synchronization
import Testing

@testable import HermesKit

/// No wall-clock thresholds. Hold back individual pages and check what can open before they answer.
@MainActor
struct SessionOpeningTests {
    @MainActor private final class Fixture {
        let gateway = ScriptedGateway()
        let channel: JSONRPCChannel
        var active: JSONRPCChannel?
        var profiles: [String]
        var canRestore = true
        lazy var list: SessionList = {
            let list = SessionList(
                sources: { [unowned self] in
                    profiles.map { SessionList.Source(profile: $0, name: $0, botChats: ["bot"]) }
                },
                channel: { [unowned self] in active }, keeps: { _ in false }, isMarked: { _ in false })
            list.canRestore = { [unowned self] _ in canRestore }
            return list
        }()

        init(_ profiles: [String]) async {
            self.profiles = profiles
            channel = JSONRPCChannel(socket: gateway.socket, heartbeatInterval: .noProbe, probeAfter: .noProbe)
            active = channel
            await channel.start()
        }

        func pair(_ start: Int, profile: String) async throws -> (stored: Int, live: Int) {
            try await waitUntilOnMain { self.gateway.socket.sent.count >= start + 2 }
            let sent = gateway.socket.sent
            #expect(sent.count == start + 2)
            let requests = sent[start...start + 1]
            for frame in requests {
                #expect(frame["params"]?["profile"]?.stringValue == profile)
                #expect(frame["params"]?["include_hidden"]?.boolValue == false)
            }
            return (
                try #require(requests.firstIndex { $0["params"]?["scope"]?.stringValue == "stored" }),
                try #require(requests.firstIndex { $0["params"]?["scope"]?.stringValue == "live" })
            )
        }

        func reply(_ index: Int, _ rows: [JSONValue] = [], next: String? = nil) async throws {
            var page: [String: JSONValue] = ["sessions": .array(rows)]
            if let next { page["next_cursor"] = .string(next) }
            _ = try await gateway.answer(index, method: "session.list", result: .object(page))
        }
    }

    private let saved: JSONValue = ["id": "report", "source": "tui", "title": "Saved title", "message_count": 17]
    private let live: JSONValue = ["id": "report", "source": "tui", "running": true]

    @Test func rememberedProfileIsFirstEvenWhenItsBotIsLast() async throws {
        let f = await Fixture(["one", "two", "three"])
        let id = try #require(SessionRef(profile: "three", storedID: "report")).id
        f.list.restore(id)
        let read = Task { await f.list.refresh() }
        try await waitUntilOnMain { !f.gateway.socket.sent.isEmpty }
        let first = try #require(f.gateway.socket.sent.first?["params"]?["profile"]?.stringValue)
        guard first == "three" else {
            await f.channel.close()
            await read.value
            Issue.record("The last session waited behind another profile")
            return
        }
        let a = try await f.pair(0, profile: "three")
        try await f.reply(a.live, [live])
        try await f.reply(a.stored, [saved, saved])
        let b = try await f.pair(2, profile: "one")
        #expect(f.list.isLoading)
        #expect(f.list.selectedID == id)
        #expect(f.list.rows.first?.title == "Saved title")
        #expect(f.list.rows.first?.isRunning == true)
        try await f.reply(b.stored, [saved])
        try await f.reply(b.live)
        let c = try await f.pair(4, profile: "two")
        try await f.reply(c.live)
        try await f.reply(c.stored, [saved])
        await read.value
        #expect(Set(f.list.rows.map(\.id)).count == 3)
        #expect(f.list.rows.filter(\.isRunning).map(\.id) == [id])
        #expect(f.list.selectedID == id)
        await f.channel.close()
    }

    @Test func switchingGatewayWithTwoRequestsInFlightDropsBothAndStopsTheRead() async throws {
        let f = await Fixture(["one", "two"])
        let read = Task { await f.list.refresh() }
        let page = try await f.pair(0, profile: "one")
        f.list.reset()
        try await f.reply(page.stored, [saved], next: "old")
        try await f.reply(page.live, [live])
        await read.value
        #expect(f.list.rows.isEmpty)
        #expect(!f.list.isLoading && !f.list.hasLoaded)
        #expect(f.gateway.socket.sent.count == 2)
        await f.channel.close()
    }

    @Test func aLatePageNeverPullsYouOutOfANewDraft() async throws {
        let f = await Fixture(["one"])
        f.list.restore(SessionRef(profile: "one", storedID: "report")?.id)
        let read = Task { await f.list.refresh() }
        let page = try await f.pair(0, profile: "one")
        try await f.reply(page.stored, [saved])
        f.list.keepNewSessionOpen()
        try await f.reply(page.live, [live])
        await read.value
        #expect(f.list.selectedID == SessionRef.newID)
        await f.channel.close()
    }

    @Test func theTwoCursorsStaySeparateAndAnIncompletePairKeepsItsPreviousRows() async throws {
        let f = await Fixture(["one"])
        let read = Task { await f.list.showMore() }
        let page = try await f.pair(0, profile: "one")
        try await f.reply(page.live, [live], next: "live-page")
        try await f.reply(page.stored, [saved], next: "stored-page")
        let next = try await f.pair(2, profile: "one")
        #expect(f.gateway.socket.sent[next.stored]["params"]?["cursor"] == "stored-page")
        #expect(f.gateway.socket.sent[next.live]["params"]?["cursor"] == "live-page")
        try await f.reply(next.stored, [saved], next: "more")
        try await f.reply(next.live, [live], next: "live-page")
        await read.value
        #expect(f.list.rows.count == 1 && f.list.hasMore)
        let original = f.list.rows
        let second = Task { await f.list.refresh() }
        let again = try await f.pair(4, profile: "one")
        try await f.reply(again.stored)
        _ = try await f.gateway.answer(again.live, method: "session.list", error: (5000, "busy"))
        await second.value
        #expect(f.list.rows == original && f.list.problem != nil)
        await f.channel.close()
    }

    @Test func openingBothSurfacesSharesAReadAndUnchangedRowsDoNotRedraw() async throws {
        let f = await Fixture(["one"])
        let read = Task { await f.list.refreshForDisplay() }
        let pair = try await f.pair(0, profile: "one")
        await f.list.refreshForDisplay()
        try await f.reply(pair.stored, [saved])
        try await f.reply(pair.live, [live])
        await read.value
        #expect(f.gateway.socket.sent.count == 2)
        let dirty = Mutex(false)
        withObservationTracking {
            _ = f.list.rows
        } onChange: {
            dirty.withLock { $0 = true }
        }
        let refresh = Task { await f.list.refresh() }
        let again = try await f.pair(2, profile: "one")
        try await f.reply(again.live, [live])
        try await f.reply(again.stored, [saved])
        await refresh.value
        #expect(!dirty.withLock { $0 })
        #expect(f.list.rows.first?.messages == 17)
        await f.channel.close()
    }

    @Test func anExplicitRefreshDuringDisplayStillPicksUpNewMessages() async throws {
        let f = await Fixture(["one"])
        let read = Task { await f.list.refreshForDisplay() }
        let pair = try await f.pair(0, profile: "one")
        await f.list.refresh()
        try await f.reply(pair.stored, [saved])
        try await f.reply(pair.live)
        let again = try await f.pair(2, profile: "one")
        try await f.reply(again.stored, [saved])
        try await f.reply(again.live, [live])
        await read.value
        #expect(f.list.rows.first?.isRunning == true)
        await f.channel.close()
    }

    @Test func neitherScopeCanRestoreABotChatAsASession() async throws {
        let f = await Fixture(["one"])
        f.list.restore(SessionRef(profile: "one", storedID: "bot")?.id)
        let read = Task { await f.list.refreshForDisplay() }
        let pair = try await f.pair(0, profile: "one")
        let canonical: JSONValue = ["id": "bot", "source": "tui", "title": "Bot Chat"]
        let compressed: JSONValue = ["id": "other", "resolved_id": "bot", "source": "web", "running": true]
        try await f.reply(pair.stored, [canonical, saved])
        try await f.reply(pair.live, [compressed])
        await read.value
        #expect(f.list.selectedID == SessionRef.newID)
        #expect(f.list.rows.map(\.title) == ["Saved title"])
        await f.channel.close()
    }
}
