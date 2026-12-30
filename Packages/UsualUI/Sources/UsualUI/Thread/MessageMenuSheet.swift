#if os(iOS)
    import SwiftUI

    /// One action in a message's menu.
    struct MessageMenuItem {
        let title: Text
        let systemImage: String
        var isDestructive = false
        var isDisabled = false
        let action: () -> Void
    }

    /// iPhone's touch-and-hold menu for a message: a sheet from the bottom, one page with reactions
    /// along the top and the actions in a single list under them. A context menu lifted the whole
    /// message over the screen, and a long reply pushed the menu half off it.
    struct MessageMenuSheet: View {
        /// `nil` where the message can't be reacted to: rooms, and anything but words.
        let react: ((String) -> Void)?
        let groups: [[MessageMenuItem]]
        /// Why the greyed-out actions can't run now.
        let note: String?
        let date: Date?
        /// Closes the sheet, then runs the action, so one that opens a sheet or the keyboard can.
        let run: (@escaping () -> Void) -> Void

        @State private var height: CGFloat = 420

        /// The page's margin, and an icon's column: every row's words start at one edge.
        private static let margin: CGFloat = 20
        private static let icon: CGFloat = 26

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let react { reactions(react) }
                    ForEach(Array(groups.filter { !$0.isEmpty }.enumerated()), id: \.offset) { index, group in
                        if index > 0 || react != nil { rule }
                        ForEach(Array(group.enumerated()), id: \.offset) { row($0.element) }
                    }
                    if note != nil || date != nil { foot }
                }
                .padding(.top, 24)
                .padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .presentationDetents([.height(height), .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Theme.pane)
        }

        /// Between one kind of action and the next. Within a kind, the rows' own room is enough.
        private var rule: some View {
            Rectangle().fill(Theme.border).frame(height: 1)
                .padding(.horizontal, Self.margin)
                .padding(.vertical, 6)
        }

        private var foot: some View {
            VStack(alignment: .leading, spacing: 4) {
                if let note { Text(note) }
                if let date { Text(date.formatted(date: .abbreviated, time: .shortened)) }
            }
            .scaledFont(size: 13)
            .foregroundStyle(Theme.secondaryInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.margin)
            .padding(.top, 10)
        }

        // MARK: Reactions

        /// One line of faces, the usual ones first; the rest are a swipe along it.
        private func reactions(_ react: @escaping (String) -> Void) -> some View {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(quickReactions + moreReactions, id: \.self) { emoji in
                        Button {
                            run { react(emoji) }
                        } label: {
                            Text(emoji).scaledFont(size: 30)
                                .frame(minWidth: 52, minHeight: 52)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PhoneIconPress())
                        .accessibilityLabel(Text("React \(emoji)"))
                    }
                }
                .padding(.horizontal, Self.margin - 8)
            }
            .scrollIndicators(.hidden)
        }

        // MARK: Actions

        private func row(_ item: MessageMenuItem) -> some View {
            Button {
                run(item.action)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: item.systemImage)
                        .scaledFont(size: 18, weight: .semibold)
                        .frame(width: Self.icon)
                    item.title.scaledFont(size: 18, weight: .medium)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(item.isDestructive ? Theme.danger : Theme.ink)
                .padding(.horizontal, Self.margin)
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhoneIconPress())
            .disabled(item.isDisabled)
        }
    }
#endif
