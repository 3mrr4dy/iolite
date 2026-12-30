#if os(iOS)
    import HermesKit
    import SwiftUI

    /// The drawer beside iPhone's pages: a search over everything, the Bots you pinned, your sessions
    /// by day with the archive folded at their end, and at the foot the gateway and Settings.
    struct PhoneDrawer<Gear: View>: View {
        let model: AppModel
        let isOpen: Bool
        /// The chat or session under the drawer.
        let opened: Contact.ID?
        @Binding var query: String
        let search: MessageSearching
        let settings: () -> Void
        let open: (Contact.ID) -> Void
        let openMessage: (MessageHit) -> Void
        @ViewBuilder let gear: Gear

        @State private var showsArchive = false
        @State private var renaming: SessionRow?
        @FocusState private var isSearching: Bool
        @Environment(\.gatewayOnline) private var isOnline

        private var list: SessionList { model.sessions }
        private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

        var body: some View {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if words.isEmpty { everything } else { results }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await Task { @MainActor in await list.refresh() }.value }
            .safeAreaBar(edge: .top, spacing: 0) { top }
            .safeAreaBar(edge: .bottom, spacing: 0) { foot }
            .softScrollEdges()
            .renamesSession($renaming, model: model)
            // As it opens, once the gateway is back, and when its Bots change.
            .onChange(of: readable, initial: true) { _, bots in
                if !bots.isEmpty { Task { await list.refresh() } }
            }
            .onChange(of: isOpen) { _, open in
                if open {
                    if !readable.isEmpty { Task { await list.refresh() } }
                } else {
                    isSearching = false
                }
            }
        }

        /// The Bots whose sessions can be read now.
        private var readable: Set<Contact.ID> {
            isOnline ? Set(model.contacts.filter { $0.kind == .agent }.map(\.id)) : []
        }

        // MARK: - The top and the foot

        private var top: some View {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Theme.secondaryInk)
                        .accessibilityHidden(true)
                    TextField(
                        "Search", text: $query, prompt: Text("Search").foregroundStyle(Theme.placeholderInk)
                    )
                    .textInputTint()
                    .focused($isSearching)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .foregroundStyle(Theme.ink)
                    if !query.isEmpty || isSearching {
                        Button {
                            query = ""
                            isSearching = false
                        } label: {
                            Image(systemName: "xmark").foregroundStyle(Theme.secondaryInk).frame(width: 30, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Close Search"))
                    }
                }
                .scaledFont(size: 16)
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Capsule())
                .onTapGesture { isSearching = true }
                .background(Theme.ink.opacity(0.08), in: Capsule())
                Button {
                    open(SessionRef.newID)
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.primaryInk)
                        .frame(width: 44, height: 44)
                        .background(Theme.primary, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PhoneIconPress())
                .accessibilityLabel(Text("New Session"))
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 10)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }

        private var foot: some View {
            HStack(spacing: 12) {
                Button(action: settings) {
                    HStack(spacing: 10) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 36, height: 36)
                            .background(Theme.ink.opacity(0.08), in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: gatewayName)
                                .scaledFont(size: 15, weight: .medium)
                                .foregroundStyle(Theme.ink)
                            HStack(spacing: 5) {
                                Circle().fill(model.link.dotColor).frame(width: 7, height: 7)
                                Text(verbatim: model.link.statusText)
                                    .scaledFont(size: 13)
                                    .foregroundStyle(Theme.secondaryInk)
                            }
                        }
                        .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Opens Settings"))
                gear
                    .buttonStyle(PhoneIconPress())
                    .font(.system(size: 21))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }

        private var gatewayName: String {
            guard let gateway = model.activeGateway else { return String(localized: "Gateway") }
            return gateway.displayName
        }

        // MARK: - Everything

        @ViewBuilder private var everything: some View {
            let pinned = pinnedChats
            if !pinned.isEmpty { PhonePinnedRow(chats: pinned, members: members, open: open) }
            let shown = model.sessionSections()
            if let draft { draftRow(draft) }
            if !shown.pinned.isEmpty { group("Pinned", shown.pinned) }
            ForEach(PhoneSessionDay.group(shown.recent), id: \.day) { group in
                self.group(group.day.title, group.rows)
            }
            if shown.count == 0, draft == nil { empty }
            if !shown.archived.isEmpty { archive(shown.archived) }
            if !list.rows.isEmpty, let problem = list.problem { problemRow(problem) }
            if list.hasMore { loadMore }
        }

        private var pinnedChats: [Contact] {
            SidebarBlock.ordered(
                model.sidebarContacts.filter { $0.isPinned && $0.snoozedUntil == nil },
                pinOrder: model.sections.pinOrder)
        }

        private func members(_ contact: Contact) -> [Contact] {
            let byID = Dictionary(
                (model.contacts + model.hiddenBots).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return ContactList.members(of: contact, in: byID)
        }

        private func group(_ title: LocalizedStringKey, _ rows: [SessionRow]) -> some View {
            Section {
                ForEach(rows) { row($0) }
            } header: {
                heading(title)
            }
        }

        private func heading(_ title: LocalizedStringKey) -> some View {
            Text(title)
                .scaledFont(size: 13, weight: .medium)
                .foregroundStyle(Theme.secondaryInk)
                .padding(.horizontal, 10)
                .padding(.top, 18)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
        }

        private func row(_ row: SessionRow) -> some View {
            PhoneDrawerSession(
                row: row, bot: model.sessionContact(for: row.id), isOpen: opened == row.id,
                hasDraft: !model.drafts[row.id].isEmpty
            ) {
                open(row.id)
            }
            .contextMenu {
                Button("Rename", systemImage: "pencil") { renaming = row }
                PhoneSessionMarkButtons(row: row, model: model)
            }
        }

        /// New Session's unsent words.
        private var draft: String? {
            let words = model.drafts[SessionRef.newID].trimmingCharacters(in: .whitespacesAndNewlines)
            return words.isEmpty ? nil : words
        }

        private func draftRow(_ words: String) -> some View {
            Button {
                open(SessionRef.newID)
            } label: {
                HStack(spacing: 10) {
                    Text(verbatim: words).scaledFont(size: 16).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    Text("Draft").scaledFont(size: 14).foregroundStyle(Theme.secondaryInk)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
            .accessibilityLabel(Text("New Session, draft: \(words)"))
        }

        /// Folded until you open it.
        private func archive(_ rows: [SessionRow]) -> some View {
            Section {
                if showsArchive { ForEach(rows) { row($0) } }
            } header: {
                Button {
                    withAnimation(.smooth(duration: 0.25)) { showsArchive.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("Archived")
                        Spacer(minLength: 0)
                        Text(rows.count, format: .number).monospacedDigit()
                        Image(systemName: showsArchive ? "chevron.down" : "chevron.forward").imageScale(.small)
                    }
                    .scaledFont(size: 14, weight: .medium)
                    .foregroundStyle(Theme.secondaryInk)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 12)
                .accessibilityLabel(Text("Archived, \(rows.count) sessions"))
                .accessibilityValue(showsArchive ? Text("Expanded") : Text("Collapsed"))
            }
        }

        // MARK: - Search

        @ViewBuilder private var results: some View {
            let chats = model.sections.ordered(model.sidebarContacts).filter { ContactList.matches($0, words) }
            let found = model.sessionSections(matching: words)
            let sessions = found.pinned + found.recent + found.archived
            let hits = search.hits(query)
            let status = search.status(query)
            if !chats.isEmpty {
                heading("Bots and rooms")
                ForEach(chats) { chat in
                    Button {
                        open(chat.id)
                    } label: {
                        ContactRow(contact: chat, members: members(chat))
                            .padding(.horizontal, 10)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if !sessions.isEmpty { group("Sessions", sessions) }
            if !hits.isEmpty {
                heading("Messages")
                ForEach(hits) { hit in
                    if let contact = chatContact(hit.contactID) {
                        Button {
                            openMessage(hit)
                        } label: {
                            MessageHitRow(hit: hit, contact: contact, members: members(contact))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            MessageSearchStatusLine(status: status).padding(.horizontal, 10).padding(.top, 12)
            if chats.isEmpty, sessions.isEmpty, hits.isEmpty, status != .searching {
                ContentUnavailableView.search(text: words).padding(.top, 60)
            }
        }

        private func chatContact(_ id: Contact.ID) -> Contact? {
            model.sidebarContacts.first { $0.id == id } ?? model.sessionContact(for: id)
        }

        // MARK: - Around the list

        private var loadMore: some View {
            Button(list.isLoading ? "Loading Older Sessions…" : "Load Older Sessions") {
                Task { await list.showMore() }
            }
            .disabled(list.isLoading)
            .scaledFont(size: 15)
            .foregroundStyle(Theme.secondaryInk)
            .frame(maxWidth: .infinity, minHeight: 44)
        }

        private func problemRow(_ problem: String) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: problem).foregroundStyle(Theme.secondaryInk)
                tryAgain
            }
            .scaledFont(size: 15)
            .padding(10)
        }

        private var tryAgain: some View {
            Button("Try Again") { Task { await list.refresh() } }
                .buttonStyle(.bordered)
                .disabled(list.isLoading)
        }

        @ViewBuilder private var empty: some View {
            if let problem = list.problem {
                ContentUnavailableView {
                    Text("Couldn't Load Sessions")
                } description: {
                    Text(verbatim: problem)
                } actions: {
                    tryAgain
                }
                .padding(.top, 60)
            } else if list.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                    .accessibilityLabel(Text("Loading sessions"))
            } else {
                ContentUnavailableView {
                    Text("No Sessions Yet")
                } description: {
                    list.hasLoaded
                        ? Text("The ones you start show here.")
                        : Text("Sessions show here once you're connected.")
                }
                .padding(.top, 60)
            }
        }
    }

    /// The pinned Bots and rooms, a row of faces with what waits on each.
    private struct PhonePinnedRow: View {
        let chats: [Contact]
        let members: (Contact) -> [Contact]
        let open: (Contact.ID) -> Void

        var body: some View {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(chats) { chat in
                        Button {
                            open(chat.id)
                        } label: {
                            VStack(spacing: 6) {
                                face(chat)
                                    .overlay(alignment: .bottomTrailing) {
                                        AvatarBadge(contact: chat).offset(x: 4, y: 3)
                                    }
                                Text(verbatim: chat.name)
                                    .scaledFont(size: 12)
                                    .foregroundStyle(Theme.secondaryInk)
                                    .lineLimit(1)
                            }
                            .frame(width: 68)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PhoneIconPress())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: SidebarSpeech.row(chat, preview: "", stamp: nil)))
                        .accessibilityAddTraits(.isButton)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
            }
            .accessibilityLabel(Text("Pinned"))
        }

        @ViewBuilder private func face(_ chat: Contact) -> some View {
            switch chat.kind {
            case .agent: AgentAvatar(contact: chat.withoutActivity, size: 50, showsStatus: false)
            case .room: RoomAvatar(members: members(chat), size: 50)
            }
        }
    }

    /// A session in the drawer: its name, one mark at most, and whose it is.
    private struct PhoneDrawerSession: View {
        let row: SessionRow
        let bot: Contact?
        let isOpen: Bool
        let hasDraft: Bool
        let open: () -> Void

        private var activity: Contact.Activity {
            bot?.activity == .needsYou ? .needsYou : row.isRunning ? .working : bot?.activity ?? .idle
        }
        private var unread: Int { isOpen ? 0 : bot?.unreadCount ?? 0 }

        var body: some View {
            Button(action: open) {
                HStack(spacing: 10) {
                    Text(verbatim: TextDirection.keepingNumberSigns(row.name))
                        .scaledFont(size: 16, weight: unread > 0 ? .semibold : .regular)
                        .foregroundStyle(Theme.ink)
                        .naturalTextDirection()
                        .lineLimit(1, accessibility: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    mark
                    if row.isPinned {
                        Image(systemName: "pin").font(.system(size: 13)).foregroundStyle(Theme.secondaryInk)
                    }
                    if let bot {
                        AgentAvatar(contact: bot.withoutActivity, size: 22, showsStatus: false)
                    }
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 46)
                .background(isOpen ? Theme.ink.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                Text(verbatim: [row.name, state, bot?.name].compactMap(\.self).joined(separator: ", "))
            )
            .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        }

        private var state: String? {
            switch activity {
            case .needsYou: String(localized: "Waiting for you")
            case .working: String(localized: "Working")
            case .idle where unread > 0: String(localized: "\(unread) unread")
            case .idle: hasDraft ? String(localized: "Draft") : nil
            }
        }

        @ViewBuilder private var mark: some View {
            if activity == .needsYou {
                NeedsYouDot(size: 10)
            } else if unread > 0 {
                ContactIndicator(needsYou: false, unreadCount: unread)
            } else if activity == .working {
                ProgressView().controlSize(.mini)
            } else if hasDraft {
                Image(systemName: "pencil").font(.system(size: 13)).foregroundStyle(Theme.secondaryInk)
            }
        }
    }

    /// The days the drawer groups sessions under.
    enum PhoneSessionDay: CaseIterable {
        case today, yesterday, week, older

        var title: LocalizedStringKey {
            switch self {
            case .today: "Today"
            case .yesterday: "Yesterday"
            case .week: "Last 7 days"
            case .older: "Older"
            }
        }

        static func of(_ date: Date?, now: Date = .now, calendar: Calendar = .current) -> Self {
            // Made a moment ago and not listed by the gateway yet.
            guard let date else { return .today }
            let days =
                calendar.dateComponents(
                    [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
                ).day ?? 0
            return days <= 0 ? .today : days == 1 ? .yesterday : days < 7 ? .week : .older
        }

        /// The days that have any, each with its sessions in the order they came.
        static func group(
            _ rows: [SessionRow], now: Date = .now, calendar: Calendar = .current
        ) -> [(day: Self, rows: [SessionRow])] {
            let days = Dictionary(grouping: rows) { of($0.lastActive, now: now, calendar: calendar) }
            return allCases.compactMap { day in days[day].map { (day, $0) } }
        }
    }
#endif
