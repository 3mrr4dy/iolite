#if os(iOS)
    import HermesKit
    import SwiftUI
    import UIKit

    /// The iPhone's three places. Sessions aren't one: they're in the drawer beside all three.
    enum PhoneTab: String, CaseIterable, Identifiable {
        case home, bots, routines

        var id: Self { self }

        var name: String {
            switch self {
            case .home: String(localized: "Home")
            case .bots: String(localized: "Bots")
            case .routines: String(localized: "Routines")
            }
        }

        var systemImage: String {
            switch self {
            case .home: "house"
            case .bots: "robot"
            case .routines: "calendar.badge.clock"
            }
        }
    }

    /// The page, and a drawer beside it that the page moves aside for, under your finger. Tapping
    /// the strip of page still showing, or pushing it back, closes the drawer. Searching, the drawer
    /// has the whole screen.
    struct PhoneShell<Drawer: View, Page: View>: View {
        @Binding var isOpen: Bool
        let opensFrom: DrawerSwipe.Start
        let isWide: Bool
        /// Made once by the parent, not by each step of a swipe: building them here rebuilt the tabs,
        /// the chat and every session's row for each frame of the drag.
        @ViewBuilder let drawer: Drawer
        @ViewBuilder let page: Page
        /// How far open it is, 0 to 1: the finger's, or on its way to `isOpen`. The one thing that
        /// moves, so nothing in the page or the drawer takes part in the animation.
        @State private var shown: CGFloat = 0
        @State private var wide: CGFloat = 0
        @State private var isMounted = false
        /// The speed the finger left the drawer at, in drawer widths a second, for the settling.
        @State private var velocity = Unobserved<CGFloat>(0)
        @Environment(\.layoutDirection) private var direction
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var scheme

        private var sign: CGFloat { direction == .rightToLeft ? -1 : 1 }

        var body: some View {
            GeometryReader { space in
                let screen = max(space.size.width, 1)
                let beside = DrawerSwipe.width(in: screen)
                let width = beside + (screen - beside) * wide
                ZStack(alignment: .leading) {
                    Theme.window.ignoresSafeArea()
                    if isMounted || shown > 0 {
                        drawer
                            .frame(width: width)
                            .offset(x: reduceMotion ? 0 : (shown - 1) * width * 0.28 * sign)
                            .opacity(shown == 0 ? 0 : 0.35 + 0.65 * Double(shown))
                            .allowsHitTesting(isOpen)
                            .accessibilityHidden(!isOpen)
                            .accessibilityAction(.escape) { isOpen = false }
                            .gesture(pan(beside))
                    }
                    page
                        .allowsHitTesting(!isOpen)
                        .accessibilityHidden(isOpen)
                        // On the page itself, so what's near the edge still takes a tap.
                        .gesture(pan(beside))
                        .overlay { veil(insets: space.safeAreaInsets, beside) }
                        .offset(x: shown * width * sign)
                }
            }
            .onChange(of: isOpen) { _, open in
                if open {
                    isMounted = true
                    // Opened by the tabs' search, the drawer is asking for the keys itself.
                    if !isWide { Self.dismissKeyboard() }
                }
                settle(open)
            }
            .onChange(of: isWide) { _, now in
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { wide = now ? 1 : 0 }
            }
            .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: isOpen)
            // Built once the first screen has settled, not in the frame that slides it in.
            .task {
                try? await Task.sleep(for: .seconds(0.8))
                if !Task.isCancelled { isMounted = true }
            }
        }

        /// Over the page while it's aside: its rounded corners, its edge, and the tap that closes.
        /// The corners are drawn over it: a mask would have the whole page drawn off screen.
        private func veil(insets: EdgeInsets, _ width: CGFloat) -> some View {
            let card = PageCard(radius: 44 * min(1, shown * 4), above: insets.top, below: insets.bottom)
            return ZStack {
                Color.black.opacity((scheme == .dark ? 0.42 : 0.1) * Double(shown)).ignoresSafeArea()
                card.fill(Theme.window, style: FillStyle(eoFill: true))
                PageCard(radius: card.radius, above: insets.top, below: insets.bottom, isEdge: true)
                    .stroke(Theme.ink.opacity(0.13), lineWidth: 1)
            }
            .opacity(shown == 0 ? 0 : 1)
            .contentShape(Rectangle())
            .onTapGesture { isOpen = false }
            .gesture(pan(width))
            .allowsHitTesting(isOpen)
            .accessibilityElement()
            .accessibilityLabel(Text("Close menu"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { isOpen = false }
            .accessibilityHidden(!isOpen || isWide)
        }

        private func settle(_ open: Bool) {
            let left = (open ? 1 : 0) - shown
            let speed = left == 0 ? 0 : min(12, max(-12, velocity.value / left))
            velocity.value = 0
            withAnimation(
                reduceMotion
                    ? .easeOut(duration: 0.14)
                    : .interpolatingSpring(duration: 0.36, bounce: 0, initialVelocity: speed)
            ) { shown = open ? 1 : 0 }
        }

        private func pan(_ width: CGFloat) -> DrawerPan {
            DrawerPan(
                start: isWide ? .nowhere : opensFrom, isOpen: isOpen, rightToLeft: direction == .rightToLeft
            ) { x in
                shown = DrawerSwipe.progress(isOpen: isOpen, translation: x * sign, width: width)
            } ended: { x, speed in
                let opens = DrawerSwipe.opens(
                    isOpen: isOpen, translation: x * sign, velocity: speed * sign, width: width)
                velocity.value = speed * sign / width
                if opens != isOpen { isOpen = opens } else { settle(opens) }
            }
        }

        static func dismissKeyboard() {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// The page's outline, over the safe areas it reaches into: what's outside its round corners, or
    /// the outline alone.
    private struct PageCard: Shape {
        var radius: CGFloat
        let above: CGFloat
        let below: CGFloat
        var isEdge = false

        var animatableData: CGFloat {
            get { radius }
            set { radius = newValue }
        }

        func path(in rect: CGRect) -> Path {
            let whole = CGRect(
                x: rect.minX, y: rect.minY - above, width: rect.width, height: rect.height + above + below)
            var path = Path(roundedRect: whole, cornerRadius: max(0, radius), style: .continuous)
            if !isEdge { path.addRect(whole) }
            return path
        }
    }

    /// The tabs, on one capsule of Liquid Glass. The lens under the chosen one follows a finger from
    /// tab to tab, and only the lens moves meanwhile: changing the page as the finger lifts keeps tab
    /// construction, focus and network work out of the drag.
    struct PhoneTabBar: View {
        let tab: PhoneTab
        let waiting: Int
        let choose: (PhoneTab) -> Void
        @GestureState private var touch: CGPoint?
        @Environment(\.layoutDirection) private var direction
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityDifferentiateWithoutColor) private var distinguish

        static let height: CGFloat = 62
        /// Between the capsule's edge and the lens.
        private static let inset: CGFloat = 4
        /// How far the bar reaches into the home indicator's room.
        static var bottom: CGFloat { UIWindow.homeIndicator > 0 ? 22 - UIWindow.homeIndicator : 8 }
        static var room: CGFloat { height + bottom + 12 }

        /// Left to right, as touches and positions are measured in either direction.
        private var places: [PhoneTab] {
            direction == .rightToLeft ? Array(PhoneTab.allCases.reversed()) : PhoneTab.allCases
        }

        var body: some View {
            GeometryReader { area in
                let width = area.size.width - Self.inset * 2
                let step = width / CGFloat(places.count)
                let point = touch.flatMap { accepts($0, width: area.size.width) ? $0 : nil }
                let candidate = point.map { place(at: $0.x, step: step) } ?? tab
                let held = point != nil && !reduceMotion
                let rest = center(of: tab, step: step)
                let least: CGFloat = Self.inset + step / 2
                let x: CGFloat = held ? min(max(point?.x ?? rest, least), area.size.width - least) : rest
                ZStack {
                    lens
                        .frame(width: step, height: Self.height - Self.inset * 2)
                        .scaleEffect(held ? 1.06 : 1)
                        .position(x: x, y: Self.height / 2)
                        .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.16), value: held)
                        // Under a finger it's where the finger is.
                        .animation(
                            touch == nil && !reduceMotion ? .spring(duration: 0.34, bounce: 0.16) : nil, value: tab
                        )
                        .allowsHitTesting(false)
                    ForEach(places) { place in
                        item(place, isLit: place == candidate)
                            .frame(width: step, height: Self.height)
                            .position(x: center(of: place, step: step), y: Self.height / 2)
                    }
                }
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($touch) { value, state, _ in state = value.location }
                        .onEnded { value in
                            guard accepts(value.location, width: area.size.width) else { return }
                            choose(place(at: value.location.x, step: step))
                        }
                )
                .sensoryFeedback(.selection, trigger: candidate)
            }
            .frame(height: Self.height)
            .glassEffect(.regular, in: Capsule())
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isTabBar)
        }

        /// A finger that wanders off the bar chooses nothing.
        private func accepts(_ point: CGPoint, width: CGFloat) -> Bool {
            (-24...width + 24).contains(point.x) && (-34...Self.height + 34).contains(point.y)
        }

        private func center(of place: PhoneTab, step: CGFloat) -> CGFloat {
            Self.inset + step * (CGFloat(places.firstIndex(of: place) ?? 0) + 0.5)
        }

        private func place(at x: CGFloat, step: CGFloat) -> PhoneTab {
            let index = Int((x - Self.inset) / max(step, 1))
            return places[min(max(index, 0), places.count - 1)]
        }

        private var lens: some View {
            Capsule()
                .fill(Theme.ink.opacity(0.13))
                .overlay { Capsule().strokeBorder(Theme.ink.opacity(distinguish ? 0.5 : 0.07), lineWidth: 1) }
        }

        private func item(_ place: PhoneTab, isLit: Bool) -> some View {
            VStack(spacing: 2) {
                Image(systemName: place.systemImage)
                    .font(.system(size: 23))
                    .frame(height: 27)
                    .overlay(alignment: .topTrailing) {
                        if place == .bots, waiting > 0 {
                            CountBadge(count: waiting).offset(x: direction == .rightToLeft ? -11 : 11, y: -4)
                        }
                    }
                Text(verbatim: place.name)
                    .font(.system(size: 11, weight: isLit ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isLit ? Theme.ink : Theme.secondaryInk)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: place.name))
            .accessibilityValue(
                place == .bots && waiting > 0 ? Text("\(waiting) waiting on you") : Text(verbatim: "")
            )
            .accessibilityAddTraits(tab == place ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { choose(place) }
            .accessibilityShowsLargeContentViewer {
                Image(systemName: place.systemImage)
                Text(verbatim: place.name)
            }
        }
    }

    /// How many things wait on you, in amber.
    struct CountBadge: View {
        let count: Int

        var body: some View {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.system(size: 11, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Theme.findCurrentInk)
                .padding(.horizontal, 4)
                .frame(minWidth: 17, minHeight: 17)
                .background(Theme.updateDot, in: Capsule())
                .accessibilityHidden(true)
        }
    }

    extension UIWindow {
        /// The app's window's own bottom safe area, the home indicator's alone (0 without one).
        static var homeIndicator: CGFloat {
            UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.windows.first }
                .first?.safeAreaInsets.bottom ?? 0
        }

        /// The same window's own top safe area: the clock's, without a navigation bar.
        static var statusBar: CGFloat {
            UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.windows.first }
                .first?.safeAreaInsets.top ?? 0
        }
    }

    extension EnvironmentValues {
        /// iPhone: the tab bar is under this page, so its message box sits above the icons.
        @Entry var overTabBar = false
        /// iPhone: shows the drawer of sessions; `nil` where there's none, as on iPad.
        @Entry var openDrawer: OpenDrawer? = nil
    }

    /// What a session's bar does about the others: shows the drawer, or starts a new one. Always
    /// equal, so a new closure redraws nothing.
    struct OpenDrawer: Equatable {
        let open: @MainActor () -> Void
        let compose: @MainActor () -> Void
        static func == (_: Self, _: Self) -> Bool { true }
    }
#endif
