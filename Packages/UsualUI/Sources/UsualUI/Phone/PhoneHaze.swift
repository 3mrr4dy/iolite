#if os(iOS)
    import SwiftUI

    /// What the conversation or a list scrolls into at the top and bottom of the iPhone: blurred more
    /// and more towards the screen's edge, and tinted with the pane so the clock, the bars and the tab
    /// icons stay readable over a bright picture.
    struct PhoneHaze: View {
        let edge: VerticalEdge
        /// How much of the pane's colour there is at the screen's edge.
        var tint = 0.9
        /// How far towards that edge the colour is at its fullest: less where bare icons stand on it.
        var reach: CGFloat = 1

        var body: some View {
            let start: UnitPoint = edge == .top ? .bottom : .top
            let end: UnitPoint = edge == .top ? .top : .bottom
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black.opacity(0.55), location: 0.35),
                            .init(color: .black, location: 0.7),
                        ], startPoint: start, endPoint: end)
                }
                .overlay {
                    // The pane's own colour gone clear: plain `.clear` greys the middle in light mode.
                    LinearGradient(
                        stops: [
                            .init(color: Theme.pane.opacity(0), location: 0),
                            .init(color: Theme.pane.opacity(tint * 0.6), location: 0.45 * reach),
                            .init(color: Theme.pane.opacity(tint), location: reach),
                        ], startPoint: start, endPoint: end)
                }
                // Scrolling over it still scrolls what's under it.
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    extension View {
        /// The soft glass of the message box's menus and the shell's own capsules: a little of the
        /// floating colour in it, so words on it read over anything.
        func phoneGlass(in shape: some Shape, interactive: Bool = false) -> some View {
            let glass = Glass.regular.tint(Theme.floating.opacity(0.45))
            return glassEffect(interactive ? glass.interactive() : glass, in: shape)
        }
    }
#endif
