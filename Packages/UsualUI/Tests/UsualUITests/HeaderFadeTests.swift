import CoreGraphics
import Testing

@testable import UsualUI

/// iPhone: what a chat's header lets through from the conversation passing under it.
struct HeaderFadeTests {
    /// An iPhone 17 Pro: the clock's 62 pt, and the bar's 44 under it.
    private let fade = HeaderFadeShape(clock: 62, bar: 106)

    @Test func nothingShowsBehindTheClockOrTheButtons() {
        for y in stride(from: CGFloat(0), through: 106, by: 2) { #expect(fade.opacity(at: y) == 1) }
    }

    @Test func itRunsOutBeforeTheFirstMessage() {
        // The conversation's own room above its first row.
        #expect(fade.height < 106 + 16)
        #expect(fade.opacity(at: fade.height) == 0)
        #expect(fade.opacity(at: 200) == 0)
    }

    @Test func neitherEndOfTheEaseIsALine() {
        let steps = stride(from: CGFloat(105), through: 121, by: 1).map(fade.opacity(at:))
        let drops = zip(steps, steps.dropFirst()).map { $0 - $1 }
        #expect(drops.allSatisfy { $0 >= 0 && $0 < 0.12 })
        #expect(fade.opacity(at: 107) > 0.98 && fade.opacity(at: 119) < 0.02)
    }

    @Test func itsStopsGoDownThePageInOrder() {
        let places = fade.stops.map(\.location)
        #expect(places.first == 0 && places.last == 1)
        #expect(places == places.sorted())
    }

    @Test func aPageThatStartsTooHighStillCoversTheButtons() {
        #expect(HeaderFadeShape(clock: 62, bar: 0) == fade)
        #expect(HeaderFadeShape(clock: 48, bar: 110).end == 110)
    }
}
