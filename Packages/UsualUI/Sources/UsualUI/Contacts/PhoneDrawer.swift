import CoreGraphics

#if os(iOS)
    import HermesKit
    import SwiftUI
    import UIKit

    /// iPhone's shell: the chat has the whole screen, and every other conversation is on a sheet under
    /// it. A swipe right anywhere in the chat, or its menu button, slides the chat aside. Under Reduce
    /// Motion nothing slides: the sheet fades in over the chat.
    struct PhoneDrawer<Side: View, Main: View>: View {
        @Binding var isOpen: Bool
        /// Off while a page is pushed over the chat, where the same swipe goes back.
        var canOpen = true
        @ViewBuilder let side: Side
        @ViewBuilder let main: Main

        /// How far the finger has moved the chat from where it rests.
        @State private var pull: CGFloat = 0
        @State private var isDragging = false
        /// Still on screen: open, or on its way shut.
        @State private var lingers = false
        @Environment(\.layoutDirection) private var direction
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            GeometryReader { space in
                let width = PhoneDrawerMotion.width(in: space.size.width)
                let shown = PhoneDrawerMotion.offset(isOpen: isOpen, pull: pull, width: width)
                let progress = min(1, shown / width)
                let sign: CGFloat = direction == .rightToLeft ? -1 : 1
                // Hidden and out of reach isn't enough: the list's rows are UIKit's, and VoiceOver and
                // the tests still found them under the chat. Shut, the sheet isn't on the screen at all.
                let isAway = !isOpen && !isDragging && !lingers
                ZStack(alignment: .leading) {
                    side
                        .frame(width: width)
                        .frame(maxHeight: .infinity)
                        .background { Theme.window.ignoresSafeArea() }
                        // Only the sheet and the chat move on this animation. What changes inside them
                        // meanwhile, such as the chat you just chose, is there at once.
                        .animation(moves) { sheet in
                            sheet
                                // It follows the chat at a slower pace, so it reads as lying under it.
                                .offset(x: reduceMotion ? 0 : -sign * width * 0.18 * (1 - progress))
                                .opacity(reduceMotion ? progress : 1)
                        }
                        .offset(x: isAway ? -sign * width * 2 : 0)
                        .opacity(isAway ? 0 : 1)
                        .allowsHitTesting(isOpen)
                        .accessibilityHidden(!isOpen)
                        .zIndex(reduceMotion ? 1 : 0)
                    main
                        .accessibilityHidden(isOpen)
                        .animation(moves) { page in
                            page
                                .overlay { cover(progress) }
                                // Drawn over the chat's near corners in the sidebar's own colour. A mask would
                                // draw the whole chat twice on every frame, scrolling and typing included.
                                .overlay { edge(reduceMotion ? 0 : min(1, progress * 8)) }
                                .offset(x: reduceMotion ? 0 : sign * shown)
                        }
                        .gesture(pan(width: width))
                    if isOpen { wayBack(width: max(44, space.size.width - width)) }
                }
            }
            .background { Theme.window.ignoresSafeArea() }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: isOpen)
            .onChange(of: isOpen) {
                // Both ways: the sidebar's search has the keyboard too, and would keep it over the chat.
                dismissKeyboard()
                AccessibilityNotification.ScreenChanged().post()
            }
            .onChange(of: isOpen || isDragging) { _, isShown in
                if isShown { lingers = true }
            }
            .task(id: isOpen || isDragging) {
                guard lingers, !isOpen, !isDragging else { return }
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { lingers = false }
            }
            // Two fingers rubbed back and forth, VoiceOver's way out.
            .accessibilityAction(.escape) { isOpen = false }
        }

        /// None while the finger has it.
        private var moves: Animation? {
            if isDragging { return nil }
            return reduceMotion ? .easeOut(duration: 0.18) : .spring(duration: 0.34, bounce: 0)
        }

        /// Dims the chat under the finger, and closes the sidebar with a tap.
        private func cover(_ progress: CGFloat) -> some View {
            Theme.window
                .opacity(0.6 * progress)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { isOpen = false }
                .allowsHitTesting(isOpen)
                .accessibilityHidden(true)
        }

        /// The chat's near corners, rounded while it's aside, and the line that parts the two sheets.
        private func edge(_ strength: CGFloat) -> some View {
            let shape = LeadingEdge(radius: PhoneDrawerMotion.cornerRadius * strength)
            return ZStack {
                shape.fill(Theme.window)
                LeadingEdge(radius: PhoneDrawerMotion.cornerRadius * strength, isLine: true)
                    .stroke(Theme.border, lineWidth: 1)
                    .opacity(strength)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        /// For VoiceOver only, over the strip of the chat in sight, whose own tap it can't find.
        private func wayBack(width: CGFloat) -> some View {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Color.clear
                    .frame(width: width)
                    .accessibilityElement()
                    .accessibilityLabel(Text("Back to the Chat"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { isOpen = false }
            }
            .allowsHitTesting(false)
            .zIndex(2)
        }

        private func pan(width: CGFloat) -> SidewaysPan {
            let sign: CGFloat = direction == .rightToLeft ? -1 : 1
            return SidewaysPan(direction: isOpen == (sign > 0) ? .left : .right, isEnabled: canOpen || isOpen) { x in
                if !isDragging {
                    isDragging = true
                    dismissKeyboard()
                }
                pull = x * sign
            } ended: { x, velocity in
                isDragging = false
                isOpen = PhoneDrawerMotion.opens(
                    wasOpen: isOpen, translation: x * sign, velocity: velocity * sign, width: width)
                pull = 0
            }
        }

        private func dismissKeyboard() {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// What rounding the leading corners takes away, or the edge that leaves as one line. Each corner is
    /// one curve that starts well before it, as the screen's own do.
    private struct LeadingEdge: Shape {
        var radius: CGFloat
        var isLine = false
        var animatableData: CGFloat {
            get { radius }
            set { radius = newValue }
        }

        func path(in rect: CGRect) -> Path {
            guard radius > 0.5 else { return Path() }
            let reach = radius * 1.25
            let bend = radius * 0.4
            func at(_ x: CGFloat, fromTop y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x, y: rect.minY + y) }
            func at(_ x: CGFloat, fromBottom y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x, y: rect.maxY - y) }
            var path = Path()
            path.move(to: at(reach, fromTop: 0))
            path.addCurve(
                to: at(0, fromTop: reach), control1: at(bend, fromTop: 0), control2: at(0, fromTop: bend))
            if isLine {
                path.addLine(to: at(0, fromBottom: reach))
            } else {
                path.addLine(to: at(0, fromTop: 0))
                path.closeSubpath()
                path.move(to: at(0, fromBottom: reach))
            }
            path.addCurve(
                to: at(reach, fromBottom: 0), control1: at(0, fromBottom: bend), control2: at(bend, fromBottom: 0))
            if !isLine {
                path.addLine(to: at(0, fromBottom: 0))
                path.closeSubpath()
            }
            return path
        }
    }

    /// Opens iPhone's sidebar from the chat's top corner, with a dot while another chat wants you.
    struct PhoneMenuButton: View {
        /// Asked in this view's own body, so another chat's news draws the button again, not the chat.
        let needsYou: () -> Bool
        let action: () -> Void

        var body: some View {
            let needsYou = needsYou()
            Button(action: action) {
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().frame(width: 20, height: 2)
                    Capsule().frame(width: 13, height: 2)
                }
                .foregroundStyle(Theme.ink)
                .overlay(alignment: .topTrailing) {
                    if needsYou { Circle().fill(Theme.primary).frame(width: 8, height: 8).offset(x: 5, y: -6) }
                }
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.clickable)
            .accessibilityLabel(Text("Bots and sessions"))
            .accessibilityValue(needsYou ? Text("Something is unread") : Text(verbatim: ""))
        }
    }

    extension EnvironmentValues {
        /// Opens New Session from a chat's bar; `nil` where the bar doesn't offer it.
        @Entry var newSession: (() -> Void)?
        /// Opens iPhone's sidebar in its search; `nil` where there's none, as on iPad.
        @Entry var searchConversations: (() -> Void)?
        /// Inside `PhoneDrawer`: a swipe right in the chat opens the sidebar, so it doesn't reply.
        @Entry var swipesToSidebar = false
    }
#endif

/// Where iPhone's chat sits over its sidebar, worked out without UIKit so the tests, which run on the
/// Mac, can check it.
enum PhoneDrawerMotion {
    /// About the screen's own corners, so the chat looks like the screen slid aside.
    static let cornerRadius: CGFloat = 40

    /// A strip of the chat stays in sight, to tap or pull back.
    static func width(in screen: CGFloat) -> CGFloat { max(1, min(screen * 0.86, 380)) }

    static func offset(isOpen: Bool, pull: CGFloat, width: CGFloat) -> CGFloat {
        let wanted = (isOpen ? width : 0) + pull
        // Past open it gives a little, then holds.
        return wanted > width ? width + min(12, (wanted - width) / 6) : max(0, wanted)
    }

    /// Where it settles as the finger lifts: the way it was flicked, or else the nearer side.
    static func opens(wasOpen: Bool, translation: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool {
        if abs(velocity) > 350 { return velocity > 0 }
        return (wasOpen ? width : 0) + translation > width / 2
    }
}
