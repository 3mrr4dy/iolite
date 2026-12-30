import CoreGraphics

/// iPhone's swipes that open and close the drawer: where one may start, which way it goes and where
/// it leaves the drawer. Apart from the recognizer, so it's tested on the Mac.
enum DrawerSwipe {
    /// How far in from the leading edge a swipe opens it. Further in, a swipe is the conversation's
    /// (reply) or a row's.
    static let edge: CGFloat = 28

    /// The share of the width a swipe has to be heading past.
    static let reach: CGFloat = 0.32

    static func starts(at x: CGFloat, width: CGFloat, isOpen: Bool, rightToLeft: Bool) -> Bool {
        isOpen || (rightToLeft ? width - x : x) <= edge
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
        let isOn: Bool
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
                guard let pan, pan.isOn, let window = touch.window else { return false }
                return DrawerSwipe.starts(
                    at: touch.location(in: window).x, width: window.bounds.width, isOpen: pan.isOpen,
                    rightToLeft: pan.rightToLeft)
            }

            func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
                guard let pan, pan.isOn, let recognizer = recognizer as? UIPanGestureRecognizer else { return false }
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
