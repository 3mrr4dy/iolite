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
}
