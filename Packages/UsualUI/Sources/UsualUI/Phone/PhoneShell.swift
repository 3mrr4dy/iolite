#if os(iOS)
    import HermesKit
    import SwiftUI
    import UIKit

    /// The iPhone's three places. Sessions aren't one: they're in the drawer beside all three.
    enum PhoneTab: String, CaseIterable, Identifiable {
        case home, bots, routines

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .home: "Home"
            case .bots: "Bots"
            case .routines: "Routines"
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

    /// The drawer and its dimming material move independently of the page.
    /// Keep the page in place so scroll position and a pending edit survive.
    struct PhoneShell<Drawer: View, Page: View>: View {
        @Binding var isOpen: Bool
        let opensBySwipe: Bool
        /// Made once by the parent, not by each step of a swipe: building them here rebuilt the tabs,
        /// the chat and every session's row for each frame of the drag.
        @ViewBuilder let drawer: Drawer
        @ViewBuilder let page: Page
        /// How far the finger has pulled the drawer, positive towards open.
        @State private var translation: CGFloat = 0
        @State private var isMounted = false
        @Environment(\.layoutDirection) private var direction
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var opaque

        private var sign: CGFloat { direction == .rightToLeft ? -1 : 1 }

        var body: some View {
            GeometryReader { space in
                let width = max(space.size.width, 1)
                let progress = min(1, max(0, (isOpen ? 1 : 0) + translation / width))
                ZStack {
                    page
                        .allowsHitTesting(!isOpen)
                        .accessibilityHidden(isOpen)
                        // On the page itself, so what's near the edge still takes a tap.
                        .gesture(pan(width, isOn: opensBySwipe && !isOpen))
                    ZStack {
                        if isMounted || isOpen || progress > 0 {
                            ZStack {
                                if !opaque { Rectangle().fill(.ultraThinMaterial) }
                                LinearGradient(
                                    colors: [
                                        Theme.window.opacity(opaque ? 1 : 0.96), Theme.pane.opacity(opaque ? 1 : 0.79),
                                    ],
                                    startPoint: .leading, endPoint: .trailing)
                            }
                            .ignoresSafeArea()
                            .opacity(progress)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                            drawer
                                .frame(width: width, height: space.size.height)
                                .contentShape(Rectangle())
                                .offset(x: reduceMotion ? 0 : (progress - 1) * width * sign)
                                .opacity(reduceMotion ? progress : min(1, progress * 3))
                                .allowsHitTesting(isOpen)
                                .accessibilityHidden(!isOpen)
                                .accessibilityAction(.escape) { isOpen = false }
                                .gesture(pan(width, isOn: isOpen))
                                .transition(reduceMotion ? AnyTransition.opacity : .move(edge: .leading))
                        }
                    }
                    // Only the drawer's: what changes in the page as it opens isn't part of the slide.
                    .animation(translation == 0 ? .smooth(duration: reduceMotion ? 0.14 : 0.3) : nil, value: isOpen)
                    .animation(translation == 0 ? .smooth(duration: 0.24) : nil, value: translation)
                }
            }
            .onChange(of: isOpen) { _, open in
                if open {
                    isMounted = true
                    Self.dismissKeyboard()
                }
            }
            // Built once the first screen has settled, not in the frame that slides it in.
            .task {
                try? await Task.sleep(for: .seconds(0.8))
                if !Task.isCancelled { isMounted = true }
            }
        }

        private func pan(_ width: CGFloat, isOn: Bool) -> DrawerPan {
            DrawerPan(isOn: isOn, isOpen: isOpen, rightToLeft: direction == .rightToLeft) { x in
                translation = x * sign
            } ended: { x, velocity in
                let opens = DrawerSwipe.opens(
                    isOpen: isOpen, translation: x * sign, velocity: velocity * sign, width: width)
                translation = 0
                if opens != isOpen { isOpen = opens }
            }
        }

        static func dismissKeyboard() {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// Only the lens moves while tracking. Changing the page on release keeps
    /// tab construction, focus and network work out of the drag.
    struct PhoneTabBar: View {
        @Binding var tab: PhoneTab
        let waiting: Int
        @GestureState private var touch: CGPoint?
        @Environment(\.layoutDirection) private var direction
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var opaque
        @Environment(\.accessibilityDifferentiateWithoutColor) private var distinguish
        @Environment(\.colorScheme) private var scheme

        private static let height: CGFloat = 48
        static var bottom: CGFloat { UIWindow.homeIndicator > 0 ? 21 - UIWindow.homeIndicator : 8 }
        static var room: CGFloat { height + bottom + 12 }

        private var places: [PhoneTab] {
            direction == .rightToLeft ? Array(PhoneTab.allCases.reversed()) : PhoneTab.allCases
        }

        var body: some View {
            GeometryReader { area in
                let width = area.size.width
                let step = width / CGFloat(places.count)
                let active = CGFloat(places.firstIndex(of: tab) ?? 0)
                let selected = active * step + step / 2
                let point = touch.flatMap { accepts($0, width: width) ? $0 : nil }
                let candidate = point.map { place(at: $0.x, width: width) } ?? tab
                let lifted = point != nil && !reduceMotion
                let center = lifted ? min(max(point?.x ?? selected, step / 2), width - step / 2) : selected
                ZStack {
                    lens(lifted: lifted)
                        .frame(width: min(step - 4, lifted ? 79 : 66), height: lifted ? 51 : 41)
                        .position(x: center, y: Self.height / 2)
                        .animation(reduceMotion ? nil : .spring(duration: 0.31, bounce: 0.19), value: lifted)
                        .animation(touch == nil && !reduceMotion ? .smooth(duration: 0.25) : nil, value: tab)
                        .allowsHitTesting(false)
                    ForEach(places, id: \.self) { place in
                        let x = step * (CGFloat(places.firstIndex(of: place) ?? 0) + 0.5)
                        let proximity = max(0, 1 - abs(x - center) / (step * 0.8))
                        icon(place, lit: place == candidate)
                            .scaleEffect(lifted ? 1 + proximity * 0.16 : 1)
                            .animation(reduceMotion ? nil : .smooth(duration: 0.17), value: lifted)
                            .frame(width: step, height: Self.height)
                            .position(x: x, y: Self.height / 2)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(place.title))
                            .accessibilityValue(
                                place == .bots && waiting > 0 ? Text("\(waiting) waiting on you") : Text(verbatim: "")
                            )
                            .accessibilityAddTraits([.isButton, tab == place ? .isSelected : []])
                            .accessibilityAction { tab = place }
                            .accessibilityShowsLargeContentViewer {
                                Image(systemName: place.systemImage)
                                Text(place.title)
                            }
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($touch) { value, state, _ in state = value.location }
                        .onEnded { value in
                            guard accepts(value.location, width: width) else { return }
                            tab = place(at: value.location.x, width: width)
                        }
                )
                .sensoryFeedback(.selection, trigger: candidate)
            }
            .frame(maxWidth: 258)
            .frame(height: Self.height)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isTabBar)
        }

        private func accepts(_ point: CGPoint, width: CGFloat) -> Bool {
            (-24...width + 24).contains(point.x) && (-34...Self.height + 34).contains(point.y)
        }

        private func place(at x: CGFloat, width: CGFloat) -> PhoneTab {
            let index = Int(x * CGFloat(places.count) / max(width, 1))
            return places[min(max(index, 0), places.count - 1)]
        }

        @ViewBuilder private func lens(lifted: Bool) -> some View {
            let shape = Capsule()
            if opaque {
                shape.fill(scheme == .dark ? Color(white: 0.23) : Color(white: 0.86))
            } else {
                shape.fill(Theme.ink.opacity(lifted ? 0.025 : 0.11))
                    .glassEffect(lifted ? .regular.interactive() : .identity, in: shape)
                    .overlay { shape.strokeBorder(Theme.ink.opacity(distinguish ? 0.42 : 0.055), lineWidth: 1) }
            }
        }

        private func icon(_ place: PhoneTab, lit: Bool) -> some View {
            Image(systemName: place.systemImage)
                .font(.system(size: 23, weight: lit ? .semibold : .regular))
                .foregroundStyle(lit ? Theme.ink : Theme.secondaryInk)
                .overlay(alignment: .topTrailing) {
                    if place == .bots, waiting > 0 { CountBadge(count: waiting).offset(x: 9, y: -7) }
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
