#if os(iOS)
    import SwiftUI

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

        /// Over a chat or room, under its floating name and buttons: the pane's colour, nearly whole
        /// behind the clock and gone just under the buttons. No material, which greys a black pane, so
        /// with nothing under it there's no band and no line. On the page that starts at the bar's
        /// lower edge, not on the conversation in it.
        func headerFade() -> some View {
            overlay(alignment: .top) {
                // Placed on the screen, not by the safe area: measured by that inside the
                // conversation, no fade was drawn (an iPhone 11, December 2026).
                GeometryReader { proxy in
                    let top = proxy.frame(in: .global).minY
                    PhoneHeaderFade(clock: UIWindow.statusBar, bar: top).offset(y: -top)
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
        let clock: CGFloat
        /// Where the bar ends.
        let bar: CGFloat
        /// How far the last of the fade reaches past the buttons, which end where the bar does.
        private static let past: CGFloat = 14

        var body: some View {
            // Never less than the system's smallest bar, wherever the page says it starts.
            let end = max(bar, clock + 44)
            let height = end + Self.past
            let start = clock / height
            func below(_ part: CGFloat) -> CGFloat { start + (1 - start) * part }
            return LinearGradient(
                stops: [
                    .init(color: Theme.pane.opacity(0.97), location: 0),
                    .init(color: Theme.pane.opacity(0.94), location: start),
                    .init(color: Theme.pane.opacity(0.74), location: below(0.4)),
                    .init(color: Theme.pane.opacity(0.34), location: below(0.7)),
                    .init(color: Theme.pane.opacity(0.08), location: below(0.9)),
                    .init(color: Theme.pane.opacity(0), location: 1),
                ], startPoint: .top, endPoint: .bottom
            )
            .frame(height: height)
            .allowsHitTesting(false)
            .overlay(alignment: .top) {
                // Words under the bar don't take taps: a near miss of a button would open a link.
                // Those under the last of the fade, and the Find bar, still do.
                Color.clear.frame(height: end).contentShape(Rectangle()).onTapGesture {}
            }
        }
    }

    private struct OpenAbove: Shape {
        func path(in rect: CGRect) -> Path {
            Path(CGRect(x: rect.minX, y: rect.minY - 1_000, width: rect.width, height: rect.height + 1_000))
        }
    }
#endif
