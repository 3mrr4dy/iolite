#if os(iOS)
    import HermesKit
    import SwiftUI

    /// iPhone's sidebar: every conversation there is, by time or by kind, on one sheet of paper. The
    /// rows, headings and notes are all plain rows of the list with nothing of the system's behind
    /// them (`phoneSidebarTraits`), so no part of it reads as a block of its own.
    extension ContactList {
        func phoneList(_ sidebar: PhoneSidebar, matching: [Contact], byID: [Contact.ID: Contact]) -> some View {
            let blocks = blocks(of: matching).filter { !isFiltering || !$0.contacts.isEmpty }
            let recent = PhoneConversation.recent(chats: contacts, sessions: sidebar.model.sessionRows)
            let jump = isSearching ? nil : unreadJump(sidebar.scope, blocks: blocks, recent: recent)
            return ScrollViewReader { proxy in
                List {
                    if isSearching {
                        results(sidebar, chats: blocks.flatMap(\.contacts), byID: byID)
                    } else {
                        notices
                        switch sidebar.scope {
                        case .recent: recentRows(sidebar, recent, byID: byID)
                        case .bots: botRows(sidebar, blocks, snoozed: snoozed(in: matching), byID: byID)
                        case .sessions: PhoneSidebarSessions(sidebar: sidebar, open: openChat)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 1)
                .contentMargins(.vertical, 6, for: .scrollContent)
                // Each way of listing starts from its top, and none turns into another row by row.
                .id(isSearching ? nil : sidebar.scope)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let jump {
                        PhoneUnreadStrip(jump: jump) {
                            withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
                                proxy.scrollTo(jump.target, anchor: .center)
                            }
                        }
                    }
                }
                .onChange(of: renaming) { _, section in
                    if let section { withAnimation { proxy.scrollTo(section) } }
                }
                .onChange(of: sidebar.open) { renaming = nil }
            }
        }

        private func openChat(_ id: Contact.ID) { selection = id }

        private func unreadJump(
            _ scope: PhoneSidebarScope, blocks: [SidebarBlock], recent: [PhoneConversation]
        ) -> UnreadJump? {
            let rows: [Contact] =
                switch scope {
                case .recent:
                    recent.compactMap { if case .chat(let contact) = $0 { contact } else { nil } }
                case .bots: blocks.filter { !isFolded($0) }.flatMap(\.contacts)
                case .sessions: []
                }
            return UnreadJump.find(rows: rows, visible: visibleRows)
        }

        // MARK: - What it lists

        /// What comes before any conversation: a crash report to send, and what waits on you.
        @ViewBuilder private var notices: some View {
            if let report = crashOffer.shown {
                CrashReportCard(
                    report: report, onGone: { crashOffer.gone() }, onShareHold: { crashOffer.holdForShare() }
                )
                .padding(.horizontal, PhonePage.washInset)
                .phoneSidebarTraits(above: 8, below: 8)
            }
            if let waiting = shownWaiting { PhoneWaitingRow(entry: waiting).phoneSidebarTraits() }
        }

        @ViewBuilder private func recentRows(
            _ sidebar: PhoneSidebar, _ recent: [PhoneConversation], byID: [Contact.ID: Contact]
        ) -> some View {
            PhoneSidebarDraft(sidebar: sidebar, open: openChat, isAmongBots: true)
            ForEach(recent) { conversation in
                switch conversation {
                case .chat(let contact): chatRow(contact, sidebar, byID: byID)
                case .session(let row):
                    PhoneSidebarSession(sidebar: sidebar, row: row, isAmongBots: true, open: openChat)
                }
            }
            if contacts.isEmpty {
                noBots(sidebar)
            } else if recent.isEmpty {
                PhoneListNote(
                    title: Text("Nothing yet"),
                    detail: Text("Chats and sessions show here once you've written in them, the latest first."))
            }
            PhoneSessionsProblem(list: sidebar.model.sessions)
        }

        @ViewBuilder private func botRows(
            _ sidebar: PhoneSidebar, _ blocks: [SidebarBlock], snoozed: [Contact], byID: [Contact.ID: Contact]
        ) -> some View {
            botActions(sidebar)
            if contacts.isEmpty {
                noBots(sidebar)
            } else if isFiltering, blocks.isEmpty, snoozed.isEmpty {
                PhoneListNote(title: Text("No unread chats")) {
                    Button("Show All Chats") { unreadOnly.wrappedValue = false }
                }
            }
            ForEach(blocks) { block in
                // Pinned chats are at the top without a word: each has its pin.
                if showsHeadings, !block.isPinned {
                    heading(block)
                        .id(block.id)
                        .padding(.horizontal, PhonePage.washInset)
                        .phoneSidebarTraits(above: 12, below: 2)
                }
                if !isFolded(block) {
                    if showsHeadings, block.contacts.isEmpty {
                        emptyHint(.phone).padding(.horizontal, PhonePage.washInset).phoneSidebarTraits(below: 8)
                    }
                    ForEach(block.contacts) { chatRow($0, sidebar, byID: byID) }
                }
            }
            if !snoozed.isEmpty {
                snoozedHeading(snoozed)
                    .padding(.horizontal, PhonePage.washInset)
                    .phoneSidebarTraits(above: 12, below: 2)
                if showsSnoozed { ForEach(snoozed) { chatRow($0, sidebar, byID: byID) } }
            }
        }

        /// Making a Bot or a room, and the unread chats, in words over the Bots.
        @ViewBuilder private func botActions(_ sidebar: PhoneSidebar) -> some View {
            let hasUnread = contacts.contains { $0.hasUnread || $0.activity == .needsYou }
            if sidebar.newBot != nil || sidebar.newRoom != nil || hasUnread || isFiltering {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) {
                        createActions(sidebar)
                        Spacer(minLength: 0)
                        unreadActions(sidebar, hasUnread: hasUnread)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        createActions(sidebar)
                        unreadActions(sidebar, hasUnread: hasUnread)
                    }
                }
                .buttonStyle(PhoneWordStyle())
                .labelStyle(PhoneWordLabel())
                .padding(.horizontal, PhonePage.washInset)
                .phoneSidebarTraits()
            }
        }

        @ViewBuilder private func createActions(_ sidebar: PhoneSidebar) -> some View {
            if let newBot = sidebar.newBot {
                Button("New Bot", systemImage: "plus", action: newBot)
            }
            if let newRoom = sidebar.newRoom {
                if sidebar.newBot == nil {
                    Button("New Room", systemImage: "plus", action: newRoom)
                } else {
                    Button("New Room", action: newRoom)
                }
            }
        }

        @ViewBuilder private func unreadActions(_ sidebar: PhoneSidebar, hasUnread: Bool) -> some View {
            if isFiltering {
                Button {
                    unreadOnly.wrappedValue = false
                } label: {
                    HStack(spacing: 6) {
                        Text("Unread")
                        Image(systemName: "xmark").imageScale(.small)
                    }
                    .foregroundStyle(Theme.primary)
                }
                .accessibilityLabel(Text("Unread Only"))
                .accessibilityHint(Text("Shows all chats"))
                .accessibilityAddTraits(.isSelected)
            } else if hasUnread {
                Menu {
                    Button("Unread Only", systemImage: "envelope.badge") { unreadOnly.wrappedValue = true }
                    if let markAllRead = sidebar.markAllRead {
                        Button("Mark All as Read", systemImage: "envelope.open", action: markAllRead)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("Unread")
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                }
            }
        }

        private func noBots(_ sidebar: PhoneSidebar) -> some View {
            PhoneListNote(title: Text(verbatim: sidebar.emptyText)) {
                if let tryAgain = sidebar.tryAgain { Button("Try Again", action: tryAgain) }
            }
        }

        /// A search goes through all of it: the Bots and rooms, the sessions, then the messages.
        @ViewBuilder private func results(
            _ sidebar: PhoneSidebar, chats: [Contact], byID: [Contact.ID: Contact]
        ) -> some View {
            let found = sidebar.model.sessionSections(matching: term)
            let sessions = found.pinned + found.recent + found.archived
            if !chats.isEmpty {
                PhoneHeading(title: "Bots")
                ForEach(chats) { chatRow($0, sidebar, byID: byID) }
            }
            if !sessions.isEmpty {
                PhoneHeading(title: "Sessions")
                ForEach(sessions) { PhoneSidebarSession(sidebar: sidebar, row: $0, isAmongBots: true, open: openChat) }
            }
            if !messages.isEmpty {
                PhoneHeading(title: "Messages")
                ForEach(messages) { hit in
                    if let contact = byID[hit.contactID] {
                        PhoneFoundMessage(hit: hit, contact: contact, members: Self.members(of: contact, in: byID)) {
                            openMessage(hit)
                        }
                    }
                }
            }
            if chats.isEmpty, sessions.isEmpty, messages.isEmpty, status != .searching {
                PhoneListNote(title: Text("Nothing matches “\(term)”"))
            }
            if searchesMessages, status != .idle {
                MessageSearchStatusLine(status: status)
                    .padding(.horizontal, PhonePage.washInset)
                    .phoneSidebarTraits(above: 12, below: 8)
            }
            // Only the ones read so far were looked through.
            PhoneOlderSessions(list: sidebar.model.sessions)
        }

        // MARK: - Rows

        private func chatRow(
            _ contact: Contact, _ sidebar: PhoneSidebar, byID: [Contact.ID: Contact]
        ) -> some View {
            PhoneSidebarChat(
                contact: contact, members: Self.members(of: contact, in: byID),
                isOpen: sidebar.open == contact.id, open: { selection = contact.id }
            ) {
                if contact.kind == .agent {
                    Button("Show Profile", systemImage: "person.crop.circle") { sidebar.showProfile(contact) }
                }
                rowMenu(contact, pinned: contact.isPinned ? allPinned : [])
            }
            .onScrollVisibilityChange(threshold: 0.6) { setVisible(contact.id, $0) }
            .onDisappear { visibleRows.remove(contact.id) }
            .modifier(swipes(for: contact))
            .phoneSidebarTraits()
        }
    }

    /// The sessions alone: a draft, what you pinned, the rest by time, and the archive folded.
    private struct PhoneSidebarSessions: View {
        let sidebar: PhoneSidebar
        let open: (Contact.ID) -> Void
        @State private var showsArchive = false

        private var list: SessionList { sidebar.model.sessions }

        var body: some View {
            let shown = sidebar.model.sessionSections()
            PhoneSidebarDraft(sidebar: sidebar, open: open, isAmongBots: false)
            // Pinned ones are at the top without a word: each has its pin.
            ForEach(shown.pinned + shown.recent) { row($0) }
            if shown.count == 0 { note }
            PhoneSessionsProblem(list: list)
            PhoneOlderSessions(list: list)
            if !shown.archived.isEmpty {
                PhoneHeading(
                    title: "Archived",
                    folded: (
                        shown.archived.count, !showsArchive,
                        { withAnimation(.smooth(duration: 0.25)) { showsArchive.toggle() } }
                    ))
                if showsArchive { ForEach(shown.archived) { row($0) } }
            }
        }

        private func row(_ row: SessionRow) -> some View {
            PhoneSidebarSession(sidebar: sidebar, row: row, isAmongBots: false, open: open)
        }

        @ViewBuilder private var note: some View {
            if list.problem != nil {
                EmptyView()
            } else if list.isLoading, !list.hasLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .accessibilityLabel(Text("Loading sessions"))
                    .phoneSidebarTraits()
            } else {
                PhoneListNote(
                    title: list.hasLoaded ? Text("No sessions yet") : Text("Sessions show here once you're connected"),
                    detail: Text("A session is a fresh start with a Bot, apart from your chat with it."))
            }
        }
    }

    /// Why the sessions couldn't all be read. What was listed stays.
    private struct PhoneSessionsProblem: View {
        let list: SessionList

        var body: some View {
            if let problem = list.problem {
                PhoneListNote(title: Text("Couldn't load sessions"), detail: Text(verbatim: problem)) {
                    Button("Try Again") { Task { await list.refresh() } }.disabled(list.isLoading)
                }
            }
        }
    }

    private struct PhoneOlderSessions: View {
        let list: SessionList

        var body: some View {
            if list.hasMore {
                Button(list.isLoading ? "Loading Older Sessions…" : "Load Older Sessions") {
                    Task { await list.showMore() }
                }
                .buttonStyle(PhoneWordStyle())
                .disabled(list.isLoading)
                .padding(.horizontal, PhonePage.washInset)
                .phoneSidebarTraits()
            }
        }
    }

    /// A message a search found, on the conversations' own grid.
    private struct PhoneFoundMessage: View {
        let hit: MessageHit
        let contact: Contact
        let members: [Contact]
        let open: () -> Void
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            Button(action: open) {
                HStack(alignment: .top, spacing: 12) {
                    PhoneConversationFace(conversation: .chat(contact), members: members)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(verbatim: contact.name)
                                .scaledFont(size: 17)
                                .foregroundStyle(Theme.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(hit.when).scaledFont(size: 13).foregroundStyle(Theme.secondaryInk).fixedSize()
                        }
                        .lineLimit(1)
                        Text(hit.styledSnippet(size: Theme.scaled(15, for: typeSize)))
                            .foregroundStyle(Theme.secondaryInk)
                            .naturalTextDirection()
                            .lineLimit(2, accessibility: 4)
                    }
                }
                .padding(.vertical, 10)
            }
            .buttonStyle(PhoneRowStyle())
            .accessibilityLabel(Text(hit.spokenLabel(in: contact.name)))
            .phoneSidebarTraits()
        }
    }

    /// A sign close to its word, in a row of words.
    private struct PhoneWordLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) {
                configuration.icon.imageScale(.small)
                configuration.title
            }
        }
    }
#endif
