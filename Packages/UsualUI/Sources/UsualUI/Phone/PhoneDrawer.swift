#if os(iOS)
    import HermesKit
    import SwiftUI

    /// Keep the gateway visible and the primary actions at the bottom, within thumb reach.
    struct PhoneDrawer<Gear: View>: View {
        let model: AppModel
        let isOpen: Bool
        /// The chat or session under the drawer.
        let opened: Contact.ID?
        let search: MessageSearching
        let settings: () -> Void
        let navigate: (PhoneTab) -> Void
        let dismiss: () -> Void
        @State private var expandedPins = false
        let open: (Contact.ID) -> Void
        let openMessage: (MessageHit) -> Void
        @ViewBuilder let gear: Gear

        /// Kept here: in `ContactsSplitView`, each letter ran the tabs and the chat under the drawer.
        @State private var query = ""
        @State private var showsArchive = false
        @State private var renaming: SessionRow?
        @FocusState private var isSearching: Bool
        @State private var searchPresented = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.gatewayOnline) private var isOnline

        private var list: SessionList { model.sessions }
        private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

        var body: some View {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if searchPresented {
                        if words.isEmpty {
                            ContentUnavailableView(
                                "Search", systemImage: "magnifyingglass",
                                description: Text("Find a Bot, session or message.")
                            ).padding(.top, 110)
                        } else {
                            results
                        }
                    } else {
                        everything
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await Task { @MainActor in await list.refresh() }.value }
            .overlay(alignment: .topTrailing) {
                if !searchPresented {
                    Button(action: dismiss) {
                        Image(systemName: "xmark").font(.system(size: 16, weight: .medium))
                            .frame(width: 44, height: 44).contentShape(Circle())
                    }
                    .buttonStyle(PhoneIconPress())
                    .phoneGlass(in: Circle(), interactive: true)
                    .accessibilityLabel("Close menu")
                    .padding(.trailing, 16).padding(.top, 8)
                }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) { foot }
            .softScrollEdges()
            .renamesSession($renaming, model: model)
            // As it opens, and while it's open once the gateway is back and when its Bots change.
            .onChange(of: isOpen ? readable : [], initial: true) { _, bots in
                if !bots.isEmpty { Task { await list.refresh() } }
            }
            .onChange(of: isOpen) { _, open in if !open { closeSearch() } }
            .onChange(of: query) { search.lookUp(query) }
            .onChange(of: search.status(query)) { _, status in
                guard status != .searching else { return }
                Trace.verbose("ui.search", "results=\(search.hits(query).count) chars=\(query.count)")
            }
        }

        /// The Bots whose sessions can be read now.
        private var readable: Set<Contact.ID> {
            isOnline ? Set(model.contacts.filter { $0.kind == .agent }.map(\.id)) : []
        }

        // MARK: - The top and the foot

        private var destinations: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(PhoneTab.allCases) { tab in
                    Button {
                        navigate(tab)
                    } label: {
                        HStack(spacing: 16) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 24, weight: .medium)).frame(width: 28)
                            Text(tab.title).scaledFont(size: 23, weight: .medium)
                            Spacer()
                        }
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DrawerPress())
                }
            }
            .padding(.trailing, 50)
            .padding(.vertical, 16)
        }

        private func closeSearch() {
            query = ""
            isSearching = false
            searchPresented = false
        }

        private var foot: some View {
            HStack(spacing: 10) {
                if searchPresented {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryInk)
                        TextField("Search", text: $query)
                            .textInputTint()
                            .focused($isSearching)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .onAppear { isSearching = true }
                        if !query.isEmpty {
                            Button {
                                query = ""; isSearching = true
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondaryInk)
                                    .frame(width: 44, height: 46).contentShape(Rectangle())
                            }
                            .accessibilityLabel("Clear search")
                        }
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, query.isEmpty ? 14 : 0)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .phoneGlass(in: Capsule())
                    Button(action: closeSearch) {
                        Image(systemName: "xmark").frame(width: 46, height: 46).contentShape(Circle())
                    }
                    .accessibilityLabel("Close Search")
                    .phoneGlass(in: Circle(), interactive: true)
                } else {
                    Button {
                        open(SessionRef.newID)
                    } label: {
                        Label("New", systemImage: "square.and.pencil")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.primaryInk)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 46)
                            .background(Theme.primary, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .accessibilityLabel(Text("New Session"))
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        Button {
                            searchPresented = true
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .frame(width: 52, height: 46).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Search")
                        gear.frame(width: 52, height: 46).contentShape(Rectangle())
                    }
                    .phoneGlass(in: Capsule())
                }
            }
            .buttonStyle(PhoneIconPress())
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: searchPresented)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }

        private var gatewayName: String {
            guard let gateway = model.activeGateway else { return String(localized: "Gateway") }
            return gateway.displayName
        }

        // MARK: - Everything

        @ViewBuilder private var everything: some View {
            destinations
            let pinned = pinnedChats
            let byID = contactsByID
            let shown = model.sessionSections()
            let count = pinned.count + shown.pinned.count
            if count > 0 {
                heading("Pinned")
                ForEach(pinned.prefix(expandedPins ? count : 3)) { chat in
                    Button {
                        open(chat.id)
                    } label: {
                        HStack(spacing: 12) {
                            switch chat.kind {
                            case .agent: AgentAvatar(contact: chat.withoutActivity, size: 23, showsStatus: false)
                            case .room: RoomAvatar(members: ContactList.members(of: chat, in: byID), size: 23)
                            }
                            Text(verbatim: chat.name).scaledFont(size: 16).lineLimit(1)
                            Spacer()
                            if chat.activity == .needsYou {
                                CountBadge(count: 1)
                            } else if chat.unreadCount > 0 {
                                Circle().fill(Theme.primary).frame(width: 8, height: 8)
                            }
                        }
                        .foregroundStyle(Theme.ink).padding(.horizontal, 10)
                        .frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(DrawerPress())
                    .accessibilityLabel(Text(verbatim: SidebarSpeech.row(chat, preview: "", stamp: nil)))
                }
                ForEach(shown.pinned.prefix(expandedPins ? count : max(0, 3 - pinned.count))) { row($0) }
                if count > 3 {
                    Button {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.23)) { expandedPins.toggle() }
                    } label: {
                        Label(
                            expandedPins ? "Show less" : "See all",
                            systemImage: expandedPins ? "chevron.up" : "chevron.down"
                        )
                        .scaledFont(size: 16).foregroundStyle(Theme.secondaryInk)
                        .padding(.horizontal, 10).frame(minHeight: 46).contentShape(Rectangle())
                    }
                    .buttonStyle(DrawerPress())
                }
            }
            if draft != nil || !shown.recent.isEmpty { heading("Sessions") }
            if let draft { draftRow(draft) }
            ForEach(shown.recent) { row($0) }
            if shown.count == 0, draft == nil { empty }
            if !shown.archived.isEmpty { archive(shown.archived) }
            if !list.rows.isEmpty, let problem = list.problem { problemRow(problem) }
            if list.hasMore { loadMore }
            Button(action: settings) {
                HStack(spacing: 8) {
                    Circle().fill(model.link.dotColor).frame(width: 8, height: 8)
                    Text(verbatim: gatewayName)
                    Text(verbatim: model.link.statusText).foregroundStyle(Theme.secondaryInk)
                }
                .scaledFont(size: 14).lineLimit(1).padding(.horizontal, 10).frame(minHeight: 48)
            }
            .buttonStyle(DrawerPress())
        }

        private var pinnedChats: [Contact] {
            SidebarBlock.ordered(
                model.sidebarContacts.filter { $0.isPinned && $0.snoozedUntil == nil },
                pinOrder: model.sections.pinOrder)
        }

        /// Made once for a list, not for each of its rows.
        private var contactsByID: [Contact.ID: Contact] {
            Dictionary((model.contacts + model.hiddenBots).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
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
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 10)
                .padding(.top, 24)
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
            let byID = contactsByID
            let status = search.status(query)
            if !chats.isEmpty {
                heading("Bots and rooms")
                ForEach(chats) { chat in
                    Button {
                        open(chat.id)
                    } label: {
                        ContactRow(contact: chat, members: ContactList.members(of: chat, in: byID))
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
                            MessageHitRow(
                                hit: hit, contact: contact, members: ContactList.members(of: contact, in: byID)
                            )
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
                VStack(spacing: 16) {
                    Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(Theme.secondaryInk)
                    Text("No results for “\(words)”").multilineTextAlignment(.center).lineLimit(3)
                    Button("New Session") {
                        closeSearch()
                        open(SessionRef.newID)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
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

    private struct DrawerPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(
                    Theme.ink.opacity(configuration.isPressed ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 14)
                )
                .animation(.easeOut(duration: configuration.isPressed ? 0.06 : 0.16), value: configuration.isPressed)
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
            .buttonStyle(DrawerPress())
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
