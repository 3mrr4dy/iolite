#if os(iOS)
    import HermesKit
    import SwiftUI

    /// The measures iPhone's sidebar and New Session share, so their words line up.
    enum PhonePage {
        /// From the edge to the words.
        static let margin: CGFloat = 20
        /// How far a row's wash reaches past its words.
        static let washInset: CGFloat = 10
        static let washRadius: CGFloat = 14
        static let face: CGFloat = 38
    }

    /// One conversation, wherever iPhone lists them: who or what it is, what's happening in it, when,
    /// and how much is unread. The two lines share one grid whether it has a face or not.
    struct PhoneConversationRow<Face: View>: View {
        let facts: PhoneRowFacts
        /// The open row's menu takes the place of the time and the marks.
        var hasMenu = false
        @ViewBuilder let face: Face
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            HStack(spacing: 12) {
                face
                VStack(alignment: .leading, spacing: 3) {
                    // At accessibility text sizes the time goes under the title, so neither is cut.
                    let first =
                        typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                    first {
                        title.frame(maxWidth: .infinity, alignment: .leading)
                        if !hasMenu, let date = facts.date {
                            Text(verbatim: ContactRow.stamp(for: date))
                                .scaledFont(size: 13)
                                .foregroundStyle(facts.hasUnread ? Theme.ink : Theme.secondaryInk)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    if !facts.detail.isEmpty || showsMark {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            detail.frame(maxWidth: .infinity, alignment: .leading)
                            if showsMark { mark }
                        }
                    }
                }
            }
            .padding(.vertical, 10)
            .padding(.trailing, hasMenu ? 34 : 0)
            .frame(minHeight: 44)
        }

        private var title: some View {
            Text(verbatim: TextDirection.keepingNumberSigns(facts.title))
                .scaledFont(size: 17, weight: facts.hasUnread || facts.needsYou ? .semibold : .regular)
                .foregroundStyle(Theme.ink)
                .naturalTextDirection()
                .lineLimit(1, accessibility: 3)
        }

        private var detail: some View {
            Text(verbatim: facts.detail)
                .scaledFont(size: 15, weight: facts.needsYou ? .medium : .regular)
                .foregroundStyle(facts.needsYou ? Theme.needsYouInk : Theme.secondaryInk)
                .naturalTextDirection()
                .lineLimit(1, accessibility: 3)
        }

        private var showsMark: Bool { !hasMenu && (facts.hasUnread || facts.isMuted || facts.isPinned) }

        /// One at most. The count is a figure under the time, not a badge over the row.
        @ViewBuilder private var mark: some View {
            if facts.unread > 0 {
                Text(verbatim: UnreadMarks.shown(facts.unread))
                    .scaledFont(size: 15, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(facts.isMuted ? Theme.secondaryInk : Theme.primary)
                    .fixedSize()
            } else if facts.isMarkedUnread {
                Circle()
                    .fill(facts.isMuted ? Theme.secondaryInk : Theme.primary)
                    .frame(width: 8, height: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
            } else {
                Image(systemName: facts.isMuted ? "bell.slash" : "pin")
                    .scaledFont(size: 12, weight: .medium)
                    .foregroundStyle(Theme.secondaryInk)
            }
        }
    }

    /// A Bot's or a room's face, or for a session, which has none of its own, a page of words.
    struct PhoneConversationFace: View {
        let conversation: PhoneConversation
        var members: [Contact] = []

        var body: some View {
            Group {
                switch conversation {
                case .chat(let contact) where contact.kind == .agent:
                    AgentAvatar(contact: contact, size: PhonePage.face)
                case .chat(let contact):
                    RoomAvatar(members: members, size: PhonePage.face, activity: contact.activity)
                case .session:
                    Image(systemName: "text.bubble")
                        .font(.system(size: 21, weight: .regular))
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
            .frame(width: PhonePage.face, height: PhonePage.face)
            .accessibilityHidden(true)
        }
    }

    /// A row under the finger: the paper takes a wash at once, and lets it go slowly. The conversation
    /// that's open keeps one in the selection's colour.
    struct PhoneRowStyle: ButtonStyle {
        var isOpen = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PhonePage.washInset)
                .background {
                    let shape = RoundedRectangle(cornerRadius: PhonePage.washRadius, style: .continuous)
                    shape
                        .fill(isOpen ? Theme.selection : .clear)
                        .overlay { shape.fill(Theme.ink.opacity(configuration.isPressed ? 0.08 : 0)) }
                        .animation(
                            configuration.isPressed ? nil : .easeOut(duration: 0.2), value: configuration.isPressed)
                }
                .contentShape(Rectangle())
        }
    }

    /// iPhone's one filled button: what the page is for.
    struct PhonePrimaryStyle: ButtonStyle {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(Theme.primaryInk)
                .lineLimit(1)
                .padding(.horizontal, 18)
                .frame(minHeight: 48)
                .background(Theme.primary, in: RoundedRectangle(cornerRadius: PhonePage.washRadius, style: .continuous))
                .opacity(configuration.isPressed ? 0.8 : 1)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(configuration.isPressed ? nil : .easeOut(duration: 0.2), value: configuration.isPressed)
                .contentShape(Rectangle())
        }
    }

    /// Words that do something, set on the page without a box around them.
    struct PhoneWordStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaledFont(size: 15, weight: .medium)
                .foregroundStyle(Theme.ink)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.5 : 1)
                .animation(configuration.isPressed ? nil : .easeOut(duration: 0.2), value: configuration.isPressed)
        }
    }

    /// A hairline between parts of a page, a step stronger with Increase Contrast.
    struct PhoneRule: View {
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.displayScale) private var scale

        var body: some View {
            Rectangle()
                .fill(contrast == .increased ? Theme.secondaryInk : Theme.border)
                .frame(height: contrast == .increased ? 1 : 2 / max(scale, 1))
                .accessibilityHidden(true)
        }
    }
#endif
