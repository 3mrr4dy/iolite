import CoreGraphics
import Testing

@testable import UsualUI

/// iPhone's swipe to the drawer: where it starts, which way it goes and where it ends.
struct DrawerSwipeTests {
    @Test func itOpensFromTheLeadingEdgeOnly() {
        #expect(DrawerSwipe.starts(at: 5, width: 390, isOpen: false, rightToLeft: false))
        #expect(!DrawerSwipe.starts(at: 60, width: 390, isOpen: false, rightToLeft: false))
        // In Arabic the leading edge is the right one.
        #expect(DrawerSwipe.starts(at: 385, width: 390, isOpen: false, rightToLeft: true))
        #expect(!DrawerSwipe.starts(at: 5, width: 390, isOpen: false, rightToLeft: true))
        // It closes from anywhere.
        #expect(DrawerSwipe.starts(at: 200, width: 390, isOpen: true, rightToLeft: false))
    }

    @Test func itOpensAwayFromTheEdgeAndClosesTowardsIt() {
        #expect(DrawerSwipe.direction(isOpen: false, rightToLeft: false) == .right)
        #expect(DrawerSwipe.direction(isOpen: true, rightToLeft: false) == .left)
        #expect(DrawerSwipe.direction(isOpen: false, rightToLeft: true) == .left)
        #expect(DrawerSwipe.direction(isOpen: true, rightToLeft: true) == .right)
    }

    @Test(arguments: [
        // A slow pull past a third, and a short flick, both open it.
        (false, 150.0, 0.0, true), (false, 40.0, 900.0, true),
        (false, 60.0, 0.0, false),
        // Pulled out and flicked back is changing your mind.
        (false, 200.0, -900.0, false),
        (true, -150.0, 0.0, false), (true, -40.0, -900.0, false), (true, -60.0, 0.0, true),
        (true, -200.0, 900.0, true),
        // Cancelled: as it was.
        (false, 0.0, 0.0, false), (true, 0.0, 0.0, true),
    ])
    func itEndsWhereTheSwipeWasGoing(isOpen: Bool, translation: Double, velocity: Double, opens: Bool) {
        #expect(
            DrawerSwipe.opens(isOpen: isOpen, translation: translation, velocity: velocity, width: 390) == opens)
    }
}
