import Foundation
import Testing

@testable import HermesKit
@testable import UsualUI

/// The counts the WhatsApp Bot's status shows.
struct WhatsAppStatusTests {
    @Test func theQueueShowsOnlyWhatIsThereAndNeverCountsStartedTwice() {
        let queue = WhatsAppStatus.Queue(
            total: 4, waiting: 2, running: 1, retryWait: 0, leaseExpired: 1, fenced: 1, oldestReceived: nil)
        #expect(queue.shownCounts.map(\.name) == ["Waiting", "In progress", "Interrupted"])
        #expect(queue.shownCounts.map(\.count).reduce(0, +) == queue.total)
    }

    @Test func noRepliesShowNoCounts() {
        let outcomes = WhatsAppStatus.Outcomes(
            processing: 0, queued: 0, sent: 0, failed: 0, unknown: 0, lastChange: nil)
        #expect(outcomes.shownCounts.isEmpty)
    }

    private func status(
        sender: WhatsAppStatus.Switch = .on, owner: WhatsAppStatus.Switch = .on, hasAssistant: Bool = true,
        worker: WhatsAppStatus.Worker = .ready, isOldPlugin: Bool = false
    ) -> WhatsAppStatus {
        WhatsAppStatus(
            checkedAt: .now, worker: worker, hasAssistant: hasAssistant, hasOwnerBridge: true, outcomes: nil,
            queue: nil, reception: isOldPlugin ? nil : .init(sender: sender, owner: owner),
            confirmations: .notReported)
    }

    @Test func saysWhatStopsRepliesEvenWithTheWorkerReady() throws {
        #expect(status().setupNote == nil)
        for (stopped, reason) in [
            (status(sender: .off), "Harkbook has no active default WuAPI sender."),
            (status(owner: .off), "Replies to you are turned off."),
            (status(hasAssistant: false), "The reply model isn't set up."),
            (status(hasAssistant: false, isOldPlugin: true), "The reply model isn't set up."),
        ] {
            #expect(
                stopped.setupNote
                    == "The assistant can't reply to you. \(reason) The worker itself is ready.")
        }
        let down = try #require(status(sender: .off, worker: .unreachable).setupNote)
        #expect(!down.contains("worker itself is ready"))
    }

    @Test func tellsAnOlderPluginFromSettingsThatCouldNotBeRead() {
        #expect(status(isOldPlugin: true).setupNote?.contains("Update the plugin") == true)
        #expect(status(owner: .unreadable).setupNote?.contains("Refresh to check again") == true)
    }

    @Test func anOfflineGatewaySaysThisIsFromTheLastCheck() {
        let reading = WhatsAppDesk.Reading(status: status(), at: .now)
        #expect(reading.ageNote(at: reading.at, isOffline: false) == nil)
        #expect(reading.ageNote(at: reading.at, isOffline: true)?.contains("offline") == true)
        #expect(reading.ageNote(at: reading.at.addingTimeInterval(300), isOffline: false)?.contains("old") == true)
    }

    @Test func confirmationsCountTheUndatedOnlyWhenThereAreSome() {
        #expect(WhatsAppStatus.Unconfirmed(total: 6, undated: 0, oldest: .now).shownCounts.map(\.count) == [6])
        #expect(WhatsAppStatus.Unconfirmed(total: 6, undated: 2, oldest: nil).shownCounts.map(\.count) == [6, 2])
        #expect(WhatsAppStatus.Unconfirmed(total: 0, undated: 0, oldest: nil).shownCounts.isEmpty)
    }
}
