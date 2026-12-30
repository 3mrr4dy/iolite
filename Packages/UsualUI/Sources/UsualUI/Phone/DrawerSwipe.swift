import CoreGraphics

/// iPhone's swipes that open and close the drawer: where one may start, which way it goes and where
/// it leaves the drawer. Apart from the recognizer, so it's tested on the Mac.
enum DrawerSwipe {
    /// Where a swipe that opens it may start.
    enum Start: Equatable {
        /// Anywhere above the message box, whose own drags (the mic, the caret) stay its own.
        case anywhere
        /// From the leading edge only: further in, a swipe is the conversation's (reply) or a row's.
        case edge
        case nowhere
    }

    /// How far in from the leading edge `Start.edge` reaches.
    static let edge: CGFloat = 28

    /// What's kept for the message box and the tabs, up from the keyboard or the screen's end.
    static let boxRoom: CGFloat = 170

    /// The share of the drawer's width a swipe has to be heading past.
    static let reach: CGFloat = 0.38

    /// The drawer's width beside the page, of which a strip stays in sight to go back to.
    static func width(in screen: CGFloat) -> CGFloat { min(screen * 0.84, 360) }

    /// `floor`: where the keyboard, or else the screen, ends.
    static func starts(
        at point: CGPoint, width: CGFloat, floor: CGFloat, from start: Start, isOpen: Bool, rightToLeft: Bool
    ) -> Bool {
        if isOpen { return true }
        let fromEdge = rightToLeft ? width - point.x : point.x
        return switch start {
        case .nowhere: false
        case .edge: fromEdge <= edge
        case .anywhere: fromEdge <= edge || point.y < floor - boxRoom
        }
    }

    /// How far open the drawer is, 0 to 1, with the finger `translation` from where it began.
    static func progress(isOpen: Bool, translation: CGFloat, width: CGFloat) -> CGFloat {
        min(1, max(0, (isOpen ? 1 : 0) + translation / max(width, 1)))
    }

    static func direction(isOpen: Bool, rightToLeft: Bool) -> PhoneSwipe.Direction {
        isOpen == rightToLeft ? .right : .left
    }

    /// Whether the drawer is open once the finger lifts. `translation` and `velocity` are positive
    /// towards open; a cancelled swipe has neither, and leaves it as it was.
    static func opens(isOpen: Bool, translation: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool {
        let end = translation + velocity * 0.2
        return end > (isOpen ? -reach : reach) * width
    }
}

#if os(iOS)
    import SwiftUI
    import UIKit

    /// The drawer's pan. UIKit's, as `SidewaysPan`: it sits on the page without covering it, so
    /// buttons and rows by the edge keep their taps, and scrolling waits only for a touch that
    /// could be this swipe.
    struct DrawerPan: UIGestureRecognizerRepresentable {
        let start: DrawerSwipe.Start
        let isOpen: Bool
        let rightToLeft: Bool
        /// The finger's sideways distance, negative to the left.
        let changed: (CGFloat) -> Void
        /// Its distance and speed as it lifts; both zero if the swipe was cancelled.
        let ended: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

        func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

        func makeUIGestureRecognizer(context: Context) -> SidewaysPan.Recognizer {
            let pan = SidewaysPan.Recognizer()
            pan.delegate = context.coordinator
            pan.maximumNumberOfTouches = 1
            context.coordinator.pan = self
            return pan
        }

        func updateUIGestureRecognizer(_ recognizer: SidewaysPan.Recognizer, context: Context) {
            context.coordinator.pan = self
        }

        func handleUIGestureRecognizerAction(_ recognizer: SidewaysPan.Recognizer, context: Context) {
            // In the window: the drawer itself moves with the finger.
            let window = recognizer.view?.window
            switch recognizer.state {
            case .began, .changed:
                changed(recognizer.translation(in: window).x)
            case .ended:
                ended(recognizer.translation(in: window).x, recognizer.velocity(in: window).x)
            case .cancelled, .failed:
                ended(0, 0)
            default:
                break
            }
        }

        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            var pan: DrawerPan?

            func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
                guard let pan, pan.isOpen || pan.start != .nowhere, let window = touch.window else { return false }
                let keys = window.keyboardLayoutGuide.layoutFrame
                return DrawerSwipe.starts(
                    at: touch.location(in: window), width: window.bounds.width,
                    floor: keys.minY > 0 ? keys.minY : window.bounds.height, from: pan.start, isOpen: pan.isOpen,
                    rightToLeft: pan.rightToLeft)
            }

            func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
                guard let pan, let recognizer = recognizer as? UIPanGestureRecognizer else { return false }
                return PhoneSwipe.outcome(
                    velocity: recognizer.velocity(in: recognizer.view),
                    direction: DrawerSwipe.direction(isOpen: pan.isOpen, rightToLeft: pan.rightToLeft),
                    scrollerTakes: false) == .begins
            }

            /// Every other pan waits for this one: scrolling, a message's swipe to reply, and iOS's
            /// swipe back, which a session at the drawer's edge doesn't have. Being a
            /// `SidewaysPan.Recognizer` keeps the reply's from making this one wait in turn, where
            /// neither would begin.
            func gestureRecognizer(
                _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
            ) -> Bool {
                other is UIPanGestureRecognizer
            }
        }
    }
#endif
