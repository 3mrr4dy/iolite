import CoreGraphics
import Foundation
import Testing

@testable import UsualUI

/// iPhone's swipe to the drawer: where it starts, which way it goes and where it ends.
struct DrawerSwipeTests {
    private func starts(
        _ x: CGFloat, _ y: CGFloat = 300, from start: DrawerSwipe.Start, isOpen: Bool = false,
        rightToLeft: Bool = false
    ) -> Bool {
        DrawerSwipe.starts(
            at: CGPoint(x: x, y: y), width: 390, floor: 844, from: start, isOpen: isOpen, rightToLeft: rightToLeft)
    }

    @Test func overAChatItOpensFromTheLeadingEdgeOnly() {
        #expect(starts(5, from: .edge))
        #expect(!starts(60, from: .edge))
        // In Arabic the leading edge is the right one.
        #expect(starts(385, from: .edge, rightToLeft: true))
        #expect(!starts(5, from: .edge, rightToLeft: true))
        #expect(!starts(5, from: .nowhere))
        // It closes from anywhere.
        #expect(starts(200, from: .nowhere, isOpen: true))
    }

    @Test func onAPageItOpensFromAnywhereAboveTheMessageBox() {
        #expect(starts(200, from: .anywhere))
        // The mic's hold and the caret's drag are the box's.
        #expect(!starts(200, 760, from: .anywhere))
        #expect(starts(5, 760, from: .anywhere))
    }

    @Test func thePageStaysInSightBesideIt() {
        for screen in [320.0, 390, 440] {
            #expect(DrawerSwipe.width(in: screen) <= screen - 50)
        }
    }

    @Test func itFollowsTheFingerNoFurtherThanItsWidth() {
        #expect(DrawerSwipe.progress(isOpen: false, translation: 90, width: 360) == 0.25)
        #expect(DrawerSwipe.progress(isOpen: true, translation: -90, width: 360) == 0.75)
        #expect(DrawerSwipe.progress(isOpen: false, translation: -50, width: 360) == 0)
        #expect(DrawerSwipe.progress(isOpen: true, translation: 50, width: 360) == 1)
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

/// The drawer's headings: calendar days, not spans of 24 hours.
struct PhoneSessionDayTests {
    @Test(arguments: [
        ("2026-12-30T00:05:00Z", PhoneSessionDay.today), ("2026-12-29T23:55:00Z", .yesterday),
        ("2026-12-28T12:00:00Z", .week), ("2026-12-24T00:00:00Z", .week), ("2026-12-23T23:59:00Z", .older),
    ])
    func aSessionGoesUnderItsDay(date: String, day: PhoneSessionDay) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try Date("2026-12-30T09:00:00Z", strategy: .iso8601)
        #expect(PhoneSessionDay.of(try Date(date, strategy: .iso8601), now: now, calendar: calendar) == day)
        #expect(PhoneSessionDay.of(nil, now: now, calendar: calendar) == .today)
    }
}
