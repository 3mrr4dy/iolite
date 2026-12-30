import Foundation
import Testing

@testable import HermesKit
@testable import UsualUI

/// iPhone's scroll up asks for one more lot of earlier messages as it comes to rest.
struct EarlierPrefetchTests {
    /// A chat of 5,000 pt on a 700 pt screen, scrolled by hand from `start` to `end`, at rest.
    private func scrolled(from start: CGFloat, to end: CGFloat, by offsets: [CGFloat] = []) -> ConversationScrollState {
        var state = ConversationScrollState()
        state.prefetchesEarlier = true
        _ = state.update(.init(contentHeight: 5_000, height: 700, offset: start))
        _ = state.scrollingByHand(true, touching: true)
        for offset in offsets + [end] {
            _ = state.update(.init(contentHeight: 5_000, height: 700, offset: offset))
        }
        _ = state.scrollingByHand(false)
        return state
    }

    @Test func aScrollUpThatRestsNearTheTopAsksOnce() {
        var state = scrolled(from: 2_000, to: 300)
        let asked = state.takeEarlierAsk()
        let again = state.takeEarlierAsk()
        #expect(asked)
        #expect(!again)
    }

    @Test(arguments: [(2_000, 1_500), (100, 400), (4_000, 4_290)] as [(CGFloat, CGFloat)])
    func aScrollThatStaysLowerGoesDownOrEndsAtTheNewestDoesNot(start: CGFloat, end: CGFloat) {
        var state = scrolled(from: start, to: end)
        let asked = state.takeEarlierAsk()
        #expect(!asked)
    }

    /// At the very top a pull has nowhere to go, and is still a reader asking for more.
    @Test func aPullPastTheTopAsks() {
        var state = scrolled(from: 0, to: 0, by: [-40])
        let asked = state.takeEarlierAsk()
        #expect(asked)
    }

    /// The rows a lot brings move the view without a hand, so one lot can't ask for the next.
    @Test func aLotDoesNotAskForTheNext() {
        var state = scrolled(from: 2_000, to: 300)
        _ = state.takeEarlierAsk()
        state.addingAbove()
        let kept = state.update(.init(contentHeight: 6_000, height: 700, offset: 300))
        #expect(kept == 1_300)
        _ = state.update(.init(contentHeight: 6_000, height: 700, offset: 1_300))
        _ = state.scrollingByHand(false)
        let asked = state.takeEarlierAsk()
        #expect(!asked)
    }

    /// Asked for while a lot is still unmeasured, the next would be placed from the wrong offset.
    @Test func aScrollOverALotOnItsWayDoesNotAsk() {
        var state = scrolled(from: 2_000, to: 600)
        _ = state.takeEarlierAsk()
        state.addingAbove()
        _ = state.scrollingByHand(true, touching: true)
        _ = state.update(.init(contentHeight: 5_000, height: 700, offset: 100))
        _ = state.scrollingByHand(false)
        let asked = state.takeEarlierAsk()
        #expect(!asked)
    }

    @Test func theMacDoesNotAsk() {
        #if os(macOS)
            #expect(!ConversationScrollState().prefetchesEarlier)
        #endif
    }
}

/// A chat left further up is shown again at the message being read.
@MainActor struct ReadingPlaceTests {
    private final class Chat {}

    private func items(_ rows: Range<Int>, firstID: Int = 0) -> [TranscriptItem] {
        rows.enumerated().map { index, row in
            var item = TranscriptItem(id: firstID + index, content: .assistant("Reply \(row)"))
            item.rowID = row
            return item
        }
    }

    /// A load numbers the items afresh, so the place is found by the message, not its number.
    @Test func thePlaceSurvivesALoadThatRenumbersTheItems() throws {
        let places = ReadingPlaces()
        let chat = Chat()
        places.rested(.message(row: 30, below: 42), in: chat, items: items(100..<140))
        let place = try #require(places.place(in: chat, items: items(120..<145)))
        #expect(place.row == 10)
        #expect(place.below == 42)
    }

    @Test func backAtTheEndThereIsNoPlace() {
        let places = ReadingPlaces()
        let chat = Chat()
        let items = items(0..<40)
        places.rested(.message(row: 30, below: 0), in: chat, items: items)
        places.rested(.end, in: chat, items: items)
        #expect(places.place(in: chat, items: items) == nil)
    }

    /// Going back builds every row down to the newest at once.
    @Test func aPlaceTooFarUpIsNotGoneBackTo() {
        let places = ReadingPlaces()
        let chat = Chat()
        let items = items(0..<300)
        places.rested(.message(row: 300 - ReadingPlaces.furthest - 1, below: 0), in: chat, items: items)
        #expect(places.place(in: chat, items: items) == nil)
        places.rested(.message(row: 300 - ReadingPlaces.furthest, below: 0), in: chat, items: items)
        #expect(places.place(in: chat, items: items) != nil)
    }

    @Test func theWindowReachesThePlaceAndNeverShrinksToIt() {
        let items = items(0..<200)
        var window = TranscriptWindow()
        window.reset(items)
        window.reach(120, in: items)
        #expect(window.start(in: items) == 120 - TranscriptWindow.reachPad)
        window.reach(190, in: items)
        #expect(window.start(in: items) == 120 - TranscriptWindow.reachPad)
    }

    @Test func thePlaceIsTheLastMessageStartedOverTheTopOfTheScreen() throws {
        let rows = RowPlaces()
        rows.tops = [4: 16, 5: 400, 7: 900]
        let reading = try #require(rows.place(at: 650))
        #expect(reading.row == 5 && reading.below == 250)
        let top = try #require(rows.place(at: 0))
        #expect(top.row == 4 && top.below == -16)
    }

    /// A load while reading further up waits for the message's place, then goes there, though the
    /// chat had been scrolled by hand.
    @Test func aLoadWhileReadingGoesBackToTheMessage() {
        var state = ConversationScrollState()
        _ = state.update(.init(contentHeight: 5_000, height: 700, offset: 4_300))
        _ = state.scrollingByHand(true)
        _ = state.update(.init(contentHeight: 5_000, height: 700, offset: 2_000))
        _ = state.scrollingByHand(false)
        state.keepPlaceInReload()
        let atOnce = state.reload(1)
        #expect(atOnce == nil)
        #expect(!state.followsEnd)
        _ = state.newLineLaidOut(at: 1_800 + ConversationOpening.phoneGap) { _ in .init(row: 3) }
        let move = state.lineMove()
        #expect(move == 1_800)
    }
}
