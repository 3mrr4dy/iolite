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

    /// The iPhone's frame: the drawer of sessions underneath at the leading side, and over it the
    /// page, which slides aside to show it.
    struct PhoneShell<Drawer: View, Page: View>: View {
        @Binding var isOpen: Bool
        /// Off in a Bot's chat, where a swipe from the edge goes back.
        let opensBySwipe: Bool
        @ViewBuilder let drawer: () -> Drawer
        @ViewBuilder let page: () -> Page

        /// The finger's way since it came down, in the reading direction.
        @State private var drag: CGFloat = 0
        @State private var isDragging = false
        @State private var hasOpened = false
        @Environment(\.layoutDirection) private var direction
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var colorScheme

        static var width: CGFloat { 318 }

        /// How far the page stands aside while the finger moves, `width` when the drawer is open.
        static func offset(isOpen: Bool, drag: CGFloat) -> CGFloat {
            min(max((isOpen ? width : 0) + drag, 0), width)
        }

        /// Whether letting go leaves the drawer open: past halfway, or flicked that way.
        static func settles(isOpen: Bool, drag: CGFloat, predicted: CGFloat) -> Bool {
            let end = (isOpen ? width : 0) + (abs(predicted) > abs(drag) ? predicted : drag)
            return end > width / 2
        }

        /// Over the page while it stands aside. In the dark it's lighter than the drawer, which is as
        /// dark as the page itself.
        private var veil: Color { colorScheme == .dark ? .white.opacity(0.06) : .black.opacity(0.12) }

        private var sign: CGFloat { direction == .rightToLeft ? -1 : 1 }

        var body: some View {
            let offset = Self.offset(isOpen: isOpen, drag: drag)
            let share = offset / Self.width
            GeometryReader { space in
                sides(offset: offset, share: share, insets: space.safeAreaInsets)
                    .frame(width: space.size.width, height: space.size.height)
            }
            .animation(isDragging ? nil : .smooth(duration: reduceMotion ? 0.12 : 0.34), value: isOpen)
            .accessibilityAction(.escape) { if isOpen { set(false) } }
            .onChange(of: isOpen) { _, open in
                if open {
                    hasOpened = true
                    Self.dismissKeyboard()
                }
            }
        }

        private func sides(offset: CGFloat, share: CGFloat, insets: EdgeInsets) -> some View {
            ZStack(alignment: .leading) {
                Theme.window.ignoresSafeArea()
                // Keep the session list off the launch path, but show it from the
                // first pixel of a swipe and preserve it on later visits.
                if hasOpened || isOpen || offset > 0 {
                    drawer()
                        .frame(width: Self.width - 6)
                        .opacity(0.4 + 0.6 * share)
                        .accessibilityHidden(!isOpen)
                        .allowsHitTesting(isOpen)
                        .transition(.identity)
                }
                page()
                    .allowsHitTesting(!isOpen)
                    .accessibilityHidden(isOpen)
                    .overlay {
                        if offset > 0 {
                            veil.opacity(share)
                                .ignoresSafeArea()
                                .contentShape(Rectangle())
                                .onTapGesture { set(false) }
                                .gesture(slide)
                                .accessibilityElement()
                                .accessibilityLabel(Text("Close Sessions"))
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { set(false) }
                        }
                    }
                    .clipShape(PageShape(corner: 44 * min(1, share * 3), insets: insets))
                    .overlay {
                        PageShape(corner: 44 * min(1, share * 3), insets: insets)
                            .stroke(Theme.ink.opacity(0.12 * share))
                            .allowsHitTesting(false)
                    }
                    .shadow(color: .black.opacity(0.22 * share), radius: 24)
                    .offset(x: offset * sign)
                    .overlay(alignment: .leading) {
                        if opensBySwipe, !isOpen { edge }
                    }
            }
        }

        /// Where a swipe opens the drawer: wide enough for a thumb, clear of the rows' own swipes.
        private var edge: some View {
            Color.clear
                .frame(width: 22)
                .contentShape(Rectangle())
                .gesture(slide)
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }

        private var slide: some Gesture {
            DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .onChanged { value in
                    isDragging = true
                    drag = value.translation.width * sign
                }
                .onEnded { value in
                    let open = Self.settles(
                        isOpen: isOpen, drag: value.translation.width * sign,
                        predicted: value.predictedEndTranslation.width * sign)
                    isDragging = false
                    withAnimation(.smooth(duration: 0.3)) {
                        drag = 0
                        isOpen = open
                    }
                }
        }

        private func set(_ open: Bool) {
            withAnimation(.smooth(duration: reduceMotion ? 0.12 : 0.34)) { isOpen = open }
        }

        static func dismissKeyboard() {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// The page's rounded edge while it stands aside, reaching under the status bar and the home
    /// indicator as the page does.
    private struct PageShape: Shape {
        var corner: CGFloat
        let insets: EdgeInsets

        var animatableData: CGFloat {
            get { corner }
            set { corner = newValue }
        }

        func path(in rect: CGRect) -> Path {
            Path(
                roundedRect: CGRect(
                    x: rect.minX, y: rect.minY - insets.top, width: rect.width,
                    height: rect.height + insets.top + insets.bottom), cornerRadius: corner, style: .continuous)
        }
    }

    /// Three bare icons over the haze, the place you're in on a soft pill. A Bot waiting on you shows
    /// as a count on Bots.
    struct PhoneTabBar: View {
        @Binding var tab: PhoneTab
        let waiting: Int
        @Namespace private var pill

        private static let height: CGFloat = 44
        /// Below the icons, from the safe area's foot: 25 pt above the screen's edge over a home
        /// indicator.
        static var bottom: CGFloat { UIWindow.homeIndicator > 0 ? 25 - UIWindow.homeIndicator : 8 }
        /// What a list keeps clear for the icons, over the safe area.
        static var room: CGFloat { height + bottom + 12 }

        var body: some View {
            HStack(spacing: 0) {
                ForEach(PhoneTab.allCases) { place in
                    Button {
                        withAnimation(.snappy(duration: 0.28)) { tab = place }
                    } label: {
                        icon(place)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(place.title))
                    .accessibilityValue(
                        place == .bots && waiting > 0 ? Text("\(waiting) waiting on you") : Text(verbatim: "")
                    )
                    .accessibilityAddTraits(tab == place ? .isSelected : [])
                    .accessibilityShowsLargeContentViewer {
                        Image(systemName: place.systemImage)
                        Text(place.title)
                    }
                }
            }
            .frame(maxWidth: 246)
            .sensoryFeedback(.selection, trigger: tab)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isTabBar)
        }

        private func icon(_ place: PhoneTab) -> some View {
            let isHere = tab == place
            return Image(systemName: place.systemImage)
                .font(.system(size: 23, weight: isHere ? .semibold : .regular))
                .foregroundStyle(isHere ? Theme.ink : Theme.secondaryInk)
                .overlay(alignment: .topTrailing) {
                    if place == .bots, waiting > 0 { CountBadge(count: waiting).offset(x: 9, y: -7) }
                }
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
                .background {
                    if isHere {
                        Capsule().fill(Theme.ink.opacity(0.1))
                            .frame(width: 64, height: 40)
                            .matchedGeometryEffect(id: "pill", in: pill)
                    }
                }
                .contentShape(Rectangle())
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
