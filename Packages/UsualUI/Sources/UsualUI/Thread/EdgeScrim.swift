import SwiftUI

/// The fade behind a chat's floating name and buttons on iPhone: the pane's whole colour from the
/// screen's top to the buttons' lower edge, then gone in a short ease. Any less behind them and a
/// message's words read through the clock and the glass.
struct HeaderFadeShape: Equatable {
    /// Where the floating buttons end, from the screen's top.
    let end: CGFloat
    /// How far the ease reaches past them: short of the first message's own 16 pt and of the NEW
    /// line's label.
    static let past: CGFloat = 14

    /// Never less than the system's smallest bar, wherever the page says it starts.
    init(clock: CGFloat, bar: CGFloat) {
        end = max(bar, clock + 44)
    }

    var height: CGFloat { end + Self.past }

    /// How much of the pane's colour there is `y` under the screen's top. Flat where it meets the
    /// whole colour and where it runs out, so neither end shows as a line.
    func opacity(at y: CGFloat) -> Double {
        let left = 1 - min(max((y - end) / Self.past, 0), 1)
        return left * left * (3 - 2 * left)
    }

    var stops: [Gradient.Stop] {
        [.init(color: Theme.pane, location: 0)]
            + (0...8).map { step in
                let y = end + Self.past * CGFloat(step) / 8
                return .init(color: Theme.pane.opacity(opacity(at: y)), location: y / height)
            }
    }
}

#if os(iOS)
    extension View {
        /// Over the conversation, under the navigation bar: a haze (`PhoneHaze`) over the top safe area
        /// (the status bar and the bar with the name) and a little past it, so the clock and the bar
        /// stay readable. The soft scroll edge alone left text sharp under the status bar.
        func topEdgeScrim() -> some View {
            overlay {
                GeometryReader { proxy in
                    PhoneHaze(edge: .top).frame(height: proxy.safeAreaInsets.top + 20)
                }
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
            }
        }

        /// Over a chat or room, under its floating name and buttons: the pane's colour, whole behind
        /// the clock and the buttons and gone just under them (`HeaderFadeShape`). No material, which
        /// greys a black pane, so with nothing under it there's no band and no line. On the page that
        /// starts at the bar's lower edge, not on the conversation in it.
        func headerFade() -> some View {
            overlay(alignment: .top) {
                // Placed on the screen, not by the safe area: measured by that inside the
                // conversation, no fade was drawn (an iPhone 11, December 2026).
                GeometryReader { proxy in
                    let top = proxy.frame(in: .global).minY
                    PhoneHeaderFade(shape: HeaderFadeShape(clock: UIWindow.statusBar, bar: top)).offset(y: -top)
                }
                .accessibilityHidden(true)
            }
        }

        /// Clipped at the sides and the bottom, and free to run up under the bar.
        func clippedBelowHeader() -> some View {
            clipShape(OpenAbove())
        }
    }

    /// From the screen's top edge down.
    private struct PhoneHeaderFade: View {
        let shape: HeaderFadeShape

        var body: some View {
            LinearGradient(stops: shape.stops, startPoint: .top, endPoint: .bottom)
                .frame(height: shape.height)
                .allowsHitTesting(false)
                .overlay(alignment: .top) {
                    // Words under the bar don't take taps: a near miss of a button would open a link.
                    // Those under the last of the fade, and the Find bar, still do.
                    Color.clear.frame(height: shape.end).contentShape(Rectangle()).onTapGesture {}
                }
        }
    }

    private struct OpenAbove: Shape {
        func path(in rect: CGRect) -> Path {
            Path(CGRect(x: rect.minX, y: rect.minY - 1_000, width: rect.width, height: rect.height + 1_000))
        }
    }
#endif
