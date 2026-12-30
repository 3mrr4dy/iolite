#if os(iOS)
    import SwiftUI

    extension EnvironmentValues {
        /// iPhone: told when a tab's large title scrolls under the bar, which then shows it.
        @Entry var titleScrolled = TitleScrolled { _ in }
    }

    /// Always equal, so a new closure redraws nothing.
    struct TitleScrolled: Equatable {
        let tell: @MainActor (Bool) -> Void
        init(_ tell: @escaping @MainActor (Bool) -> Void) { self.tell = tell }
        static func == (_: Self, _: Self) -> Bool { true }
    }

    /// A tab's name at the top of what it scrolls. The three tabs share one navigation bar, which
    /// can't follow three scroll views with a large title of its own.
    struct PhonePageTitle: View {
        let tab: PhoneTab
        @Environment(\.titleScrolled) private var scrolled

        var body: some View {
            Text(verbatim: tab.name)
                .scaledFont(size: 34, weight: .bold)
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .onScrollVisibilityChange(threshold: 0.3) { scrolled.tell(!$0) }
                // Bots' list lets go of a row that scrolls away. Routines keeps its title, which
                // appears again, still out of sight, whenever a chat over it closes.
                .onAppear { if tab == .bots { scrolled.tell(false) } }
                .onDisappear { if tab == .bots { scrolled.tell(true) } }
        }
    }

    /// Rows that belong together, on one card with a hairline between them.
    struct PhoneCard<Content: View>: View {
        /// Where the hairlines start, in from the leading edge: under the words, past an avatar.
        var ruleInset: CGFloat = 16
        @ViewBuilder let content: Content

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous)
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        row
                        if row.id != rows.last?.id {
                            Theme.hairline.frame(height: 1).padding(.leading, ruleInset)
                        }
                    }
                }
            }
            .background(Theme.card, in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Theme.hairline) }
        }
    }

    /// A whole row that lights up under the finger, as a list's does.
    struct PhoneRowPress: ButtonStyle {
        var radius: CGFloat = 0

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .contentShape(Rectangle())
                .background(
                    Theme.ink.opacity(configuration.isPressed ? 0.09 : 0),
                    in: RoundedRectangle(cornerRadius: radius, style: .continuous)
                )
                .animation(.easeOut(duration: configuration.isPressed ? 0.05 : 0.2), value: configuration.isPressed)
        }
    }

    extension View {
        /// A sheet's or a pushed page's list on the app's own near-black, not the system's grey.
        func phoneSheetGround() -> some View {
            scrollContentBackground(.hidden).background(Theme.window)
        }
    }
#endif
