#if os(iOS)
    import HermesKit
    import SwiftUI

    /// A session's name in the bar, plain: its title, and under it the Bot it's with, or what is going
    /// on (`NameLine`). A touch opens the Bot's profile.
    struct PhoneSessionTitle: View {
        let title: String
        let botName: String
        let note: LinkNote?
        let workingSince: Date?
        let reply: WorkingRow.Words?
        let action: (() -> Void)?
        @State private var shownNote: LinkNote?
        @AppStorage(AppPreferences.advancedViewKey) private var advanced = false
        @Environment(\.namePillRoom) private var room

        private static let lineSize: CGFloat = 12
        private var line: NameLine? {
            NameLine.choose(link: shownNote, reply: reply, workingSince: workingSince, advanced: advanced)
        }

        var body: some View {
            Button {
                action?()
            } label: {
                VStack(spacing: 1) {
                    Text(verbatim: title)
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                    status
                }
                .lineLimit(1)
                .frame(maxWidth: room)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(action == nil)
            .keyboardShortcut("i", modifiers: .command)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityShowsLargeContentViewer()
            .delayedLinkNote(note, into: $shownNote)
            .animation(.smooth(duration: 0.2), value: line)
        }

        @ViewBuilder private var status: some View {
            switch line {
            case .link(let note): LinkNoteLine(note: note, size: Self.lineSize)
            case .working(let since): WorkingNameLine(since: since, size: Self.lineSize, short: true)
            case .reply(let words, let since): ReplyNameLine(words: words, since: since, size: Self.lineSize)
            case nil:
                Text(verbatim: botName).scaledFont(size: Self.lineSize).foregroundStyle(Theme.secondaryInk)
            }
        }
    }

    /// Rename, Pin and Archive at the top of a session's `…`. Archiving leaves it.
    struct PhoneSessionItems: View {
        let row: SessionRow
        let model: AppModel
        let rename: () -> Void
        let leave: () -> Void

        var body: some View {
            Section {
                Button("Rename", systemImage: "pencil", action: rename)
                PhoneSessionMarkButtons(row: row, model: model, archived: leave)
            }
        }
    }

    extension View {
        /// In the drawer's app, a session has the drawer's button where Back would be: the others are
        /// there, not on a page under this one.
        func opensDrawerFromBar(_ drawer: OpenDrawer?) -> some View {
            navigationBarBackButtonHidden(drawer != nil)
                .toolbar {
                    if let drawer {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                drawer.open()
                            } label: {
                                Image(systemName: "line.3.horizontal")
                            }
                            .accessibilityLabel(Text("Sessions"))
                        }
                    }
                }
        }
    }
#endif
