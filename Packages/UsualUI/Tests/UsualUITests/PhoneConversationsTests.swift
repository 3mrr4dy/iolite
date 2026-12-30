import Foundation
import Testing

@testable import HermesKit
@testable import UsualUI

struct PhoneConversationsTests {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func chat(_ id: String, minutesAgo: Double?, snoozedUntil: Date? = nil, unread: Int = 0) -> Contact {
        var contact = Contact(id: id, name: id.capitalized, unreadCount: unread)
        contact.lastActive = minutesAgo.map { now.addingTimeInterval(-$0 * 60) }
        contact.snoozedUntil = snoozedUntil
        return contact
    }

    private func session(
        _ id: String, minutesAgo: Double?, title: String? = "Plan", archived: Bool = false
    ) throws -> SessionRow {
        var row = SessionRow(ref: try #require(SessionRef(profile: "forge", storedID: id)))
        row.title = title
        row.lastActive = minutesAgo.map { now.addingTimeInterval(-$0 * 60) }
        row.isArchived = archived
        return row
    }

    @Test func recentPutsChatsAndSessionsInOneOrder() throws {
        let plan = try session("a", minutesAgo: 5)
        let recent = PhoneConversation.recent(
            chats: [chat("atlas", minutesAgo: 10), chat("ops", minutesAgo: 1)], sessions: [plan])
        #expect(recent.map(\.id) == ["ops", plan.id, "atlas"])
    }

    @Test func recentLeavesOutWhatWasPutAwayOrNeverWrittenTo() throws {
        let archived = try session("a", minutesAgo: 2, archived: true)
        let recent = PhoneConversation.recent(
            chats: [
                chat("snoozed", minutesAgo: 1, snoozedUntil: now.addingTimeInterval(600)),
                chat("untouched", minutesAgo: nil), chat("marked", minutesAgo: nil, unread: 1),
            ], sessions: [archived])
        #expect(recent.map(\.id) == ["marked"])
    }

    @Test func conversationsOfOneMomentKeepTheirOrder() {
        let chats = ["c", "a", "b"].map { chat($0, minutesAgo: 3) }
        #expect(PhoneConversation.recent(chats: chats, sessions: []).map(\.id) == ["c", "a", "b"])
    }

    @Test func resumeRowsFitTheRoom() {
        // A whole iPhone, then with the keyboard up, then with no room under the heading.
        #expect(PhoneResume.rows(of: 9, in: 560, heading: 176, each: 64) == PhoneResume.most)
        #expect(PhoneResume.rows(of: 2, in: 560, heading: 176, each: 64) == 2)
        #expect(PhoneResume.rows(of: 9, in: 290, heading: 176, each: 64) == 1)
        #expect(PhoneResume.rows(of: 9, in: 150, heading: 176, each: 64) == 0)
        #expect(PhoneResume.rows(of: 0, in: 560, heading: 176, each: 64) == 0)
    }

    @Test func aRowSaysWhatsHappeningBeforeWhatWasSaid() {
        var forge = chat("forge", minutesAgo: 1)
        forge.preview = "Done"
        #expect(PhoneRowFacts(forge, isMuted: false, draft: nil).detail == "Done")
        #expect(PhoneRowFacts(forge, isMuted: false, draft: "And then").detail == "Draft: And then")
        forge.activity = .working
        #expect(PhoneRowFacts(forge, isMuted: false, draft: "And then").detail == "Working · Done")
        forge.activity = .needsYou
        let waiting = PhoneRowFacts(forge, isMuted: false, draft: nil)
        #expect(waiting.detail == "Waiting for you")
        #expect(waiting.needsYou)
    }

    @Test func aSessionSaysItsStateThenWhoItsWith() throws {
        var row = try session("a", minutesAgo: 1)
        row.preview = "Write the plan"
        #expect(PhoneRowFacts(row, contact: nil, bot: "Session with Forge", draft: nil).detail == "Session with Forge")
        #expect(PhoneRowFacts(row, contact: nil, bot: nil, draft: nil).detail == "Write the plan")
        row.isRunning = true
        #expect(PhoneRowFacts(row, contact: nil, bot: "Forge", draft: nil).detail == "Working")
        // Named after how it starts, it doesn't say that twice.
        let unnamed = try session("b", minutesAgo: 1, title: nil)
        #expect(PhoneRowFacts(unnamed, contact: nil, bot: nil, draft: nil).detail.isEmpty)
    }

    @Test func aDraftIsOneLineAndSpaceIsNone() {
        #expect(PhoneRowFacts.oneLine(" one\n\n two ") == "one two")
        #expect(PhoneRowFacts.oneLine(" \n ") == nil)
        #expect(PhoneRowFacts.oneLine(nil) == nil)
    }

    @Test func theSidebarFollowsTheFingerAndSettlesTheWayItsFlicked() {
        let width = PhoneDrawerMotion.width(in: 390)
        // A strip of the chat, wide enough to tap, stays in sight.
        #expect(390 - width >= 44)
        #expect(PhoneDrawerMotion.width(in: 1000) == 380)
        #expect(PhoneDrawerMotion.offset(isOpen: false, pull: -40, width: width) == 0)
        #expect(PhoneDrawerMotion.offset(isOpen: true, pull: 600, width: width) <= width + 12)
        #expect(PhoneDrawerMotion.opens(wasOpen: false, translation: 30, velocity: 900, width: width))
        #expect(!PhoneDrawerMotion.opens(wasOpen: true, translation: -30, velocity: -900, width: width))
        #expect(!PhoneDrawerMotion.opens(wasOpen: false, translation: width * 0.4, velocity: 0, width: width))
    }
}
