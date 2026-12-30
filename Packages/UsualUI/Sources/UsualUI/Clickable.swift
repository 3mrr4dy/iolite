import SwiftUI

extension View {
    /// The pointing hand on the Mac over anything that answers a click, so you can tell what does.
    /// The plain arrow stays while it's disabled. iPhone has no pointer to change.
    public func clickable() -> some View {
        modifier(Clickable())
    }
}

extension View {
    /// On iPhone, a hit area at least 44 pt each way around a control drawn `width` by `height`,
    /// without moving anything: the extra spills over what's around it. Use inside a button's
    /// label, after its frame. The Mac keeps its pointer-sized targets.
    func touchTarget(width: CGFloat, height: CGFloat) -> some View {
        #if os(iOS)
            let dx = max(0, 44 - width) / 2
            let dy = max(0, 44 - height) / 2
            return padding(.horizontal, dx).padding(.vertical, dy).contentShape(Rectangle())
                .padding(.horizontal, -dx).padding(.vertical, -dy)
        #else
            return self
        #endif
    }
}

#if os(iOS)
    /// A finger's target: the whole of what it's on, gaps between words included, and at least 44 pt
    /// each way however small it's drawn. It reaches past the edges by `spill` at most, so it stays
    /// off a neighbour's.
    struct FingerArea: Shape {
        var spill: CGFloat = 12

        func path(in rect: CGRect) -> Path {
            Path(
                rect.insetBy(
                    dx: -min(spill, max(0, 44 - rect.width) / 2), dy: -min(spill, max(0, 44 - rect.height) / 2)))
        }
    }

    /// iPhone's plain button: the whole label answers, and it dims and gives a little under the finger.
    struct PhonePressStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .contentShape(FingerArea())
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.55 : 1)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                // At once under the finger, and easing as it lifts.
                .animation(configuration.isPressed ? nil : .easeOut(duration: 0.22), value: configuration.isPressed)
        }
    }
#endif

private struct Clickable: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        #if os(macOS)
            content.pointerStyle(isEnabled ? .link : nil)
        #else
            content
        #endif
    }
}

/// A button style with the pointing hand on the Mac: `.clickable` is `.plain`, and
/// `.clickable(.bordered)` wraps any other style. On the Mac a bordered or glass one is drawn as the
/// web's (`DesktopFilledButtonStyle`). `.automatic` stays the system's, which toolbars, alerts and
/// menus lay out themselves, and so does tinted glass, whose colour is its caller's. Like any style
/// it reaches every button inside what it's set on, so `RootView` sets `.clickable(.automatic)` for
/// buttons that pick no style.
public struct ClickableButtonStyle<Base: PrimitiveButtonStyle>: PrimitiveButtonStyle {
    let base: Base

    public func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
            if let tone = Self.desktopTone {
                Button(configuration)
                    .buttonStyle(DesktopFilledButtonStyle(tone: tone))
                    .desktopFocusRing(in: Capsule())
            } else {
                ZoomedButton(configuration: configuration, zooms: Self.drawsOwnLabel).buttonStyle(base).clickable()
            }
        #else
            // A plain button answers only where its words are drawn, and shows nothing as it's pressed.
            if Base.self == PlainButtonStyle.self {
                Button(configuration).buttonStyle(PhonePressStyle())
            } else {
                Button(configuration).buttonStyle(base)
            }
        #endif
    }

    #if os(macOS)
        /// How the Mac draws this one itself; `nil` where the system does.
        static var desktopTone: DesktopFilledButtonStyle.Tone? {
            if Base.self == BorderedButtonStyle.self { return .soft }
            if Base.self == BorderedProminentButtonStyle.self { return .primary }
            if Base.self == GlassButtonStyle.self { return .floating }
            return nil
        }

        /// The Mac's own bordered and glass buttons set their label's font themselves, whatever the
        /// window's font.
        private static var drawsOwnLabel: Bool {
            Base.self == DefaultButtonStyle.self || Base.self == GlassProminentButtonStyle.self
        }
    #endif
}

#if os(macOS)
    /// A bordered button's label at the window's zoom. The Mac's bordered buttons ignore the font
    /// around them and set their label's for their control size, so a zoomed window gives the label
    /// a font of its own. At actual size the button is left as it was made.
    struct ZoomedButton: View {
        let configuration: PrimitiveButtonStyleConfiguration
        let zooms: Bool
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(\.controlSize) private var controlSize

        var body: some View {
            if zooms, dynamicTypeSize != .large {
                Button(role: configuration.role, action: configuration.trigger) {
                    configuration.label.font(.system(size: labelSize * Zoom.factor(dynamicTypeSize)))
                }
            } else {
                Button(configuration)
            }
        }

        /// The size each control size gives its label at actual size.
        private var labelSize: CGFloat {
            switch controlSize {
            case .mini: 9
            case .small: 11
            case .extraLarge: 15
            default: 13
            }
        }
    }
#endif

/// A bare icon in a square of `side`, the whole square its target: the frame and shape are inside
/// the label, where the button and its pointing hand see them. Set after the button, they only
/// moved it, and the hand and the click were on the glyph alone (December 2026).
struct IconButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    var side: CGFloat = 32
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                #if os(macOS)
                    .scaledFont(size: DesktopControls.iconGlyph)
                    .foregroundStyle(Theme.secondaryInk)
                #endif
                .zoomedFrame(width: side, height: side)
                #if os(macOS)
                    .hoverHighlight(in: Circle())
                #endif
                #if os(iOS)
                    .contentShape(FingerArea())
                #else
                    .contentShape(Rectangle())
                #endif
        }
        #if os(macOS)
            .buttonStyle(.clickable)
            .desktopFocusRing(in: Circle())
        #else
            .buttonStyle(.clickable(.borderless))
        #endif
    }
}

extension PrimitiveButtonStyle where Self == ClickableButtonStyle<PlainButtonStyle> {
    public static var clickable: Self { ClickableButtonStyle(base: .plain) }
}

extension PrimitiveButtonStyle {
    public static func clickable<Base: PrimitiveButtonStyle>(_ base: Base) -> Self
    where Self == ClickableButtonStyle<Base> {
        ClickableButtonStyle(base: base)
    }
}

#if os(macOS)
    /// A chat's row or tile in the sidebar: it opens as the button goes down, as the Mac's own
    /// lists select, not when it comes back up. A click holds the button for about a tenth of a
    /// second, which a `Button` waits out before it acts; the button's own action still runs on
    /// release (and for the keyboard and VoiceOver), where opening the chat already open changes
    /// nothing. Plain otherwise: the row shows its own selection.
    struct OpensOnPress: ButtonStyle {
        let open: () -> Void

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .onChange(of: configuration.isPressed) { _, pressed in if pressed { open() } }
                .clickable()
        }
    }
#endif
