import Observation
import Testing

@testable import UsualUI

/// The rows on screen in the list of Bots, which only the unread pill hears of.
@MainActor
struct VisibleRowsTests {
    @Test func aRowSaidAgainToBeWhereItIsWakesNothing() {
        let rows = VisibleRows()
        rows.set("scout", true)
        #expect(rows.ids == ["scout"])

        let woke = Woke()
        withObservationTracking {
            _ = rows.ids
        } onChange: {
            woke.value = true
        }
        rows.set("scout", true)
        rows.set("atlas", false)
        #expect(!woke.value)

        rows.set("scout", false)
        #expect(woke.value)
        #expect(rows.ids.isEmpty)
    }

    /// `onChange` runs in place, on the test's own actor.
    private final class Woke: @unchecked Sendable { var value = false }
}
