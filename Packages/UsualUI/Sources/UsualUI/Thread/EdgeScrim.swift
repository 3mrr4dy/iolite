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
    }
#endif
