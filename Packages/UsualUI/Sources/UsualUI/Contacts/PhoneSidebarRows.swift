#if os(iOS)
    import HermesKit
    import SwiftUI

    /// What iPhone's sidebar needs besides the chats `ContactList` has (`ContactList.sidebar`).
    struct PhoneSidebar {
        let model: AppModel
        let scope: PhoneSidebarScope
        /// The chat on screen, Bot's or session's.
        let open: Contact.ID?
        let renaming: Binding<SessionRow?>
        /// Why there are no Bots to list, and what to do about it.
        let emptyText: String
        let tryAgain: (() -> Void)?
        /// `nil` where they can't be made.
        let newBot: (() -> Void)?
        let newRoom: (() -> Void)?
        let markAllRead: (() -> Void)?
        let showProfile: (Contact) -> Void

        /// Then every session is with it, and its name says nothing.
        @MainActor var hasOneBot: Bool { model.contacts.count(where: { $0.kind == .agent }) == 1 }
    }

    extension View {
        /// A row on the sidebar's paper: its own insets, and no separator or fill of the system's.
        /// Always the last modifier on a row. Under a context menu or swipe actions the list doesn't
        /// see these, and draws its own insets and white rows with lines between them.
        func phoneSidebarTraits(above: CGFloat = 1, below: CGFloat = 1) -> some View {
            listRowInsets(
                EdgeInsets(
                    top: above, leading: PhonePage.margin - PhonePage.washInset, bottom: below,
                    trailing: PhonePage.margin - PhonePage.washInset)
            )
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
    }

    /// A conversation you can open. The one that's open shows its menu; the rest have it held down.
    struct PhoneSidebarRow<Face: View, Items: View>: View {
        let facts: PhoneRowFacts
        let isOpen: Bool
        let open: () -> Void
        @ViewBuilder let face: Face
        @ViewBuilder let items: Items

        var body: some View {
            Button(action: open) {
                PhoneConversationRow(facts: facts, hasMenu: isOpen) { face }
            }
            .buttonStyle(PhoneRowStyle(isOpen: isOpen))
            .accessibilityLabel(Text(verbatim: facts.spoken))
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            .overlay(alignment: .trailing) {
                if isOpen {
                    Menu {
                        items
                    } label: {
                        Image(systemName: "ellipsis")
                            .scaledFont(size: 17, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.clickable)
                    .accessibilityLabel(Text("Actions for \(facts.title)"))
                }
            }
            .contentShape(
                .contextMenuPreview, RoundedRectangle(cornerRadius: PhonePage.washRadius, style: .continuous)
            )
            .contextMenu { items }
        }
    }

    /// A Bot's chat or a room. What you left unsent in it is read here, in the row, so typing in one
    /// chat never draws the list again; the open chat's own is in front of you.
    struct PhoneSidebarChat<Items: View>: View {
        let contact: Contact
        let members: [Contact]
        let isOpen: Bool
        let open: () -> Void
        @ViewBuilder let items: Items
        @Environment(\.drafts) private var drafts
        @Environment(\.pushSettings) private var push

        var body: some View {
            let draft = isOpen ? nil : PhoneRowFacts.oneLine(drafts?[contact.id])
            PhoneSidebarRow(
                facts: PhoneRowFacts(contact, isMuted: push?.isQuiet(contact.id) == true, draft: draft),
                isOpen: isOpen, open: open
            ) {
                PhoneConversationFace(conversation: .chat(contact), members: members)
                    .opacity(contact.snoozedUntil == nil ? 1 : 0.6)
            } items: {
                items
            }
        }
    }

    /// A session, with what can be done to it in its menu and its swipes.
    struct PhoneSidebarSession: View {
        let sidebar: PhoneSidebar
        let row: SessionRow
        /// Among Bots it says what it is and who with; among sessions its words start at the margin.
        let isAmongBots: Bool
        let open: (Contact.ID) -> Void
        @Environment(\.drafts) private var drafts

        private var isOpen: Bool { sidebar.open == row.id }

        var body: some View {
            let contact = sidebar.model.sessionContact(for: row.id)
            let name = contact?.name ?? row.ref.profile
            PhoneSidebarRow(
                facts: PhoneRowFacts(
                    row, contact: contact,
                    bot: isAmongBots
                        ? String(localized: "Session with \(name)") : sidebar.hasOneBot ? nil : name,
                    draft: isOpen ? nil : PhoneRowFacts.oneLine(drafts?[row.id])),
                isOpen: isOpen, open: { open(row.id) }
            ) {
                if isAmongBots { PhoneConversationFace(conversation: .session(row)) }
            } items: {
                actions.rename
                if !row.isArchived { actions.pin }
                actions.archive
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if !row.isArchived { actions.pin.tint(.orange) }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                actions.archive.tint(.indigo)
                actions.rename.tint(.gray)
            }
            .phoneSidebarTraits()
        }

        private var actions: PhoneSessionActions {
            PhoneSessionActions(model: sidebar.model, row: row, renaming: sidebar.renaming)
        }
    }

    /// New Session's unsent words, a tap from going on with them. Not listed while it's open.
    struct PhoneSidebarDraft: View {
        let sidebar: PhoneSidebar
        let open: (Contact.ID) -> Void
        let isAmongBots: Bool

        var body: some View {
            if sidebar.open != SessionRef.newID,
                let words = PhoneRowFacts.oneLine(sidebar.model.drafts[SessionRef.newID])
            {
                let facts = PhoneRowFacts(
                    title: String(localized: "New Session"), detail: String(localized: "Draft: \(words)"))
                Button {
                    open(SessionRef.newID)
                } label: {
                    PhoneConversationRow(facts: facts) {
                        if isAmongBots { PhoneRowSymbol(name: "square.and.pencil") }
                    }
                }
                .buttonStyle(PhoneRowStyle())
                .accessibilityLabel(Text(verbatim: facts.spoken))
                .phoneSidebarTraits()
            }
        }
    }

    /// What's waiting on you, in every chat at once (`WaitingSheet`).
    struct PhoneWaitingRow: View {
        let entry: WaitingEntry
        var hasSymbol = true

        var body: some View {
            Button(action: entry.open) {
                HStack(spacing: 12) {
                    if hasSymbol { PhoneRowSymbol(name: "hand.raised", ink: Theme.needsYouInk) }
                    Text("Waiting on you")
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(Theme.needsYouInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: UnreadMarks.shown(entry.count))
                        .scaledFont(size: 15, weight: .bold)
                        .monospacedDigit()
                        .foregroundStyle(Theme.needsYouInk)
                    Image(systemName: "chevron.forward")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.needsYouInk)
                }
                .frame(minHeight: 54)
            }
            .buttonStyle(PhoneRowStyle())
            .accessibilityLabel(Text("Waiting on you, \(entry.count)"))
        }
    }

    /// A line drawing where a Bot has its face.
    struct PhoneRowSymbol: View {
        let name: String
        var ink = Theme.secondaryInk

        var body: some View {
            Image(systemName: name)
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(ink)
                .frame(width: PhonePage.face, height: PhonePage.face)
                .accessibilityHidden(true)
        }
    }

    /// A part of the list, in the same type as a section of yours (`SectionHeader`).
    struct PhoneHeading: View {
        let title: LocalizedStringResource
        /// Folds: how many rows it hides, and what a tap does.
        var folded: (count: Int, isFolded: Bool, toggle: () -> Void)?

        var body: some View {
            Group {
                if let folded {
                    Button(action: folded.toggle) {
                        HStack(spacing: 8) {
                            words
                            Image(systemName: "chevron.down")
                                .scaledFont(size: 12, weight: .semibold)
                                .foregroundStyle(Theme.secondaryInk)
                                .rotationEffect(.degrees(folded.isFolded ? -90 : 0))
                            Spacer(minLength: 0)
                            if folded.isFolded {
                                Text(folded.count, format: .number)
                                    .scaledFont(size: 15)
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.secondaryInk)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.clickable)
                    .accessibilityLabel(Text(title))
                    .accessibilityValue(folded.isFolded ? Text("Folded, \(folded.count)") : Text("Open"))
                    .accessibilityAddTraits(.isHeader)
                } else {
                    words
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .bottomLeading)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .padding(.horizontal, PhonePage.washInset)
            .phoneSidebarTraits(above: 10, below: 2)
        }

        private var words: some View {
            Text(title)
                .scaledFont(size: SectionNameField.titleSize, weight: .semibold, design: .serif)
                .foregroundStyle(Theme.ink)
        }
    }

    /// Where a list has nothing to show: what goes there, and what to do.
    struct PhoneListNote<Actions: View>: View {
        let title: Text
        var detail: Text?
        @ViewBuilder let actions: Actions

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                title.scaledFont(size: 17, weight: .semibold).foregroundStyle(Theme.ink)
                detail?.scaledFont(size: 15).foregroundStyle(Theme.secondaryInk)
                actions.buttonStyle(PhoneWordStyle())
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PhonePage.washInset)
            .phoneSidebarTraits(above: 18, below: 8)
        }
    }

    extension PhoneListNote where Actions == EmptyView {
        init(title: Text, detail: Text? = nil) {
            self.init(title: title, detail: detail) { EmptyView() }
        }
    }

    /// "2 unread below", under the list and not over it, while unread chats are scrolled out of sight.
    struct PhoneUnreadStrip: View {
        let jump: UnreadJump
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: 8) {
                    Image(systemName: jump.isBelow ? "arrow.down" : "arrow.up").scaledFont(size: 13, weight: .bold)
                    Text(jump.isBelow ? "\(jump.count) unread below" : "\(jump.count) unread above")
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.primary)
                .padding(.horizontal, PhonePage.margin)
            }
            .buttonStyle(PhoneWordStyle())
            .background(Theme.window)
            .overlay(alignment: .top) { PhoneRule() }
            .accessibilityHint(Text("Scrolls to it"))
        }
    }
#endif
