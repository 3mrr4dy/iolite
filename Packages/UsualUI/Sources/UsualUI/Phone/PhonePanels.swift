#if os(iOS)
    import SwiftUI
    import UIKit

    /// The message box's menus on iPhone: panels of soft glass over a blurred page, growing from the
    /// button that opened them. Drawn by the shell, over the navigation bar, and in the app's own
    /// window, so the keyboard stays where it is while one shows.
    @MainActor @Observable final class PhonePanels {
        struct Panel: Identifiable {
            let id = UUID()
            /// The button, in the window.
            let anchor: CGRect
            /// The message box the button is in, which stays clear.
            let box: PhoneBoxPlace
            let width: CGFloat
            let label: LocalizedStringKey
            let content: AnyView
        }

        private(set) var shown: Panel?

        func show(
            from anchor: CGRect, in box: PhoneBoxPlace, width: CGFloat, label: LocalizedStringKey,
            @ViewBuilder _ content: () -> some View
        ) {
            let panel = Panel(anchor: anchor, box: box, width: width, label: label, content: AnyView(content()))
            withAnimation(.spring(duration: 0.3, bounce: 0.18)) { shown = panel }
        }

        func close() {
            guard shown != nil else { return }
            withAnimation(.smooth(duration: 0.18)) { shown = nil }
        }
    }

    /// Where a message box is in the window, for the panels its buttons open.
    @MainActor @Observable final class PhoneBoxPlace {
        var frame = CGRect.zero
        var cornerRadius: CGFloat = 0
    }

    extension EnvironmentValues {
        /// The message box this is in.
        @Entry var phoneBoxPlace: PhoneBoxPlace? = nil
        /// Where the message box shows its menus; `nil` where nothing draws them.
        @Entry var phonePanels: PhonePanels? = nil
    }

    extension View {
        /// Draws the panels of the message boxes inside, over all of this.
        func phonePanelHost(_ panels: PhonePanels) -> some View {
            environment(\.phonePanels, panels)
                .accessibilityHidden(panels.shown != nil)
                .overlay { PhonePanelHost(panels: panels) }
        }
    }

    private struct PhonePanelHost: View {
        let panels: PhonePanels
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.layoutDirection) private var direction

        /// The least from the screen's sides, and from the box to the panel's foot.
        private static let margin: CGFloat = 8
        private static let gap: CGFloat = 10

        var body: some View {
            GeometryReader { space in
                let frame = space.frame(in: .global)
                ZStack(alignment: .topLeading) {
                    if let panel = panels.shown {
                        let box = panel.box.frame
                        scrim(around: box.offsetBy(dx: -frame.minX, dy: -frame.minY), radius: panel.box.cornerRadius)
                        let width = min(panel.width, frame.width - Self.margin * 2)
                        let x = Self.x(of: panel.anchor, box: box, width: width, in: frame)
                        let foot = box.minY - frame.minY - Self.gap
                        panel.content
                            .environment(\.layoutDirection, direction)
                            .frame(width: width)
                            .frame(maxHeight: max(160, foot - 56), alignment: .bottom)
                            .fixedSize(horizontal: false, vertical: true)
                            .phoneGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                            .shadow(color: .black.opacity(0.16), radius: 28, y: 10)
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel(Text(panel.label))
                            .accessibilityAddTraits(.isModal)
                            .accessibilityAction(.escape) { panels.close() }
                            .frame(width: frame.width, height: max(0, foot), alignment: .bottomLeading)
                            .offset(x: x)
                            .transition(grow(from: panel.anchor, x: x, width: width, screen: frame.width))
                            .id(panel.id)
                    }
                }
            }
            // Placed by the button's own frame, which counts from the left in either direction.
            .environment(\.layoutDirection, .leftToRight)
            .ignoresSafeArea()
        }

        /// On the button's side: level with the box's left end for one in the screen's left half,
        /// else with its right end, and inside the margins either way.
        static func x(of anchor: CGRect, box: CGRect, width: CGFloat, in screen: CGRect) -> CGFloat {
            let leading = box.minX - screen.minX
            let trailing = box.maxX - screen.minX - width
            let wanted = anchor.midX < screen.midX ? leading : trailing
            return min(max(wanted, margin), max(margin, screen.width - margin - width))
        }

        /// The page blurred and dimmed, but for the box the panel belongs to.
        private func scrim(around box: CGRect, radius: CGFloat) -> some View {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Theme.pane.opacity(0.5))
                .opacity(0.92)
                .mask {
                    Rectangle()
                        .overlay(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: radius)
                                .frame(width: box.width, height: box.height)
                                .offset(x: box.minX, y: box.minY)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                }
                .contentShape(Rectangle())
                .onTapGesture { panels.close() }
                .accessibilityHidden(true)
                .transition(.opacity)
        }

        private func grow(from anchor: CGRect, x: CGFloat, width: CGFloat, screen: CGFloat) -> AnyTransition {
            if reduceMotion { return .opacity }
            // The frame is the screen's width, so the point is measured across it.
            let point = UnitPoint(x: (anchor.midX - x) / max(screen, 1), y: 1)
            return .scale(scale: 0.86, anchor: point).combined(with: .opacity)
        }
    }

    /// A row in a panel: an icon or a picture, its words, and what's at its end.
    struct PhonePanelRow<Icon: View, Trailing: View>: View {
        let title: Text
        var detail: String? = nil
        var isPicked = false
        let action: () -> Void
        @ViewBuilder let icon: Icon
        @ViewBuilder let trailing: Trailing

        var body: some View {
            Button(action: action) {
                HStack(spacing: 14) {
                    icon.frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        title.scaledFont(size: 17).foregroundStyle(Theme.ink).lineLimit(1, accessibility: 2)
                        if let detail {
                            Text(verbatim: detail).scaledFont(size: 13).foregroundStyle(Theme.secondaryInk).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    trailing
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePanelPress())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
        }
    }

    extension PhonePanelRow where Icon == PhonePanelIcon, Trailing == EmptyView {
        init(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) {
            self.init(title: Text(title), action: action) {
                PhonePanelIcon(systemImage: systemImage)
            } trailing: {
                EmptyView()
            }
        }
    }

    struct PhonePanelIcon: View {
        let systemImage: String

        var body: some View {
            Image(systemName: systemImage).font(.system(size: 20)).foregroundStyle(Theme.ink).accessibilityHidden(true)
        }
    }

    struct PhonePanelCheck: View {
        var body: some View {
            Image(systemName: "checkmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .accessibilityHidden(true)
        }
    }

    private struct PhonePanelPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(Theme.ink.opacity(configuration.isPressed ? 0.08 : 0), in: Capsule().inset(by: 4))
        }
    }

    struct PhonePanelDivider: View {
        var body: some View {
            Theme.ink.opacity(0.09).frame(height: 1).padding(.horizontal, 18).padding(.vertical, 6)
                .accessibilityHidden(true)
        }
    }
#endif
