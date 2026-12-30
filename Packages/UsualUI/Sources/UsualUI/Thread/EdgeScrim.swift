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

        /// Over a chat's conversation, under its floating name and buttons: the pane's colour, nearly
        /// whole behind the clock and gone by the bar's lower edge. No material, which greys a black
        /// pane, so with nothing under it there's no band and no line. Words passing under the bar
        /// don't take taps: a near miss of a button would open a link.
        func headerFade() -> some View {
            overlay {
                GeometryReader { proxy in
                    LinearGradient(
                        stops: [
                            .init(color: Theme.pane.opacity(0.96), location: 0),
                            .init(color: Theme.pane.opacity(0.9), location: 0.42),
                            .init(color: Theme.pane.opacity(0.6), location: 0.68),
                            .init(color: Theme.pane.opacity(0.22), location: 0.87),
                            .init(color: Theme.pane.opacity(0), location: 1),
                        ], startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: proxy.safeAreaInsets.top)
                    .contentShape(Rectangle())
                    .onTapGesture {}
                }
                .ignoresSafeArea(.container, edges: .top)
                .accessibilityHidden(true)
            }
        }

        /// Clipped at the sides and the bottom, and free to run up under the bar.
        func clippedBelowHeader() -> some View {
            clipShape(OpenAbove())
        }
    }

    private struct OpenAbove: Shape {
        func path(in rect: CGRect) -> Path {
            Path(CGRect(x: rect.minX, y: rect.minY - 1_000, width: rect.width, height: rect.height + 1_000))
        }
    }
#endif
