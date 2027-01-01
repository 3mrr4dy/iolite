#if os(iOS)
    import HermesKit
    import SwiftUI

    /// Beside the page: search and a new session at the top, the three places, what you pinned, your
    /// sessions by day, and at the foot the gateway with Settings. Searching, it has the whole screen.
    struct PhoneDrawer<Gear: View>: View {
        let model: AppModel
        let isOpen: Bool
        /// The chat or session under the drawer.
        let opened: Contact.ID?
        /// The tab under it, with no chat over it.
        let tab: PhoneTab
        let search: MessageSearching
        /// Also set from the tabs' search, which opens the drawer with it.
        @Binding var isSearching: Bool
        let settings: () -> Void
        let navigate: (PhoneTab) -> Void
        let open: (Contact.ID) -> Void
        let openMessage: (MessageHit) -> Void
        @ViewBuilder let gear: Gear

        /// Kept here: in `ContactsSplitView`, each letter ran the tabs and the chat under the drawer.
        @State private var query = ""
        @State private var showsArchive = false
        @State private var expandedPins = false
        @State private var renaming: SessionRow?
        @FocusState private var focused: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.gatewayOnline) private var isOnline

        private static var margin: CGFloat { 12 }
        private static var pinsShown: Int { 4 }

        private var list: SessionList { model.sessions }
        private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

        var body: some View {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !isSearching || words.isEmpty {
                        everything
                    } else {
                        results
                    }
                }
                .padding(.horizontal, Self.margin)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await Task { @MainActor in await list.refresh() }.value }
            .safeAreaBar(edge: .top, spacing: 0) { head }
            .safeAreaBar(edge: .bottom, spacing: 0) { if !isSearching { foot } }
            .softScrollEdges()
            .renamesSession($renaming, model: model)
            // As it opens, and while it's open once the gateway is back and when its Bots change.
            .task(id: isOpen ? readable : []) {
                guard isOpen, !readable.isEmpty else { return }
                // A cached drawer can slide into place before merging fresh rows. If the
                // user closes it in the meantime, skip the read altogether.
                if list.hasLoaded { try? await Task.sleep(for: .milliseconds(360)) }
                guard !Task.isCancelled else { return }
                await Task { @MainActor in await list.refreshForDisplay() }.value
            }
            .onChange(of: isOpen) { _, open in if !open { closeSearch() } }
            .onChange(of: focused) { _, now in if now { isSearching = true } }
            // Asked for by the tabs: the keyboard comes up as the drawer comes in.
            .onChange(of: isSearching, initial: true) { _, now in if now { focused = true } }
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

        private var head: some View {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.secondaryInk)
                        .accessibilityHidden(true)
                    TextField("Search", text: $query, prompt: Text("Search").foregroundStyle(Theme.placeholderInk))
                        .textInputTint()
                        .scaledFont(size: 17)
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button {
                            query = ""
                            focused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondaryInk)
                                .frame(width: 40, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, query.isEmpty ? 14 : 2)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Capsule())
                .onTapGesture { focused = true }
                .phoneGlass(in: Capsule())
                if isSearching {
                    round("xmark", label: "Close Search", action: closeSearch)
                } else {
                    round("square.and.pencil", label: "New Session") { open(SessionRef.newID) }
                }
            }
            .buttonStyle(PhoneIconPress())
            .padding(.horizontal, Self.margin + 4)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }

        private func round(
            _ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void
        ) -> some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .accessibilityLabel(Text(label))
            .phoneGlass(in: Circle(), interactive: true)
        }

        private func closeSearch() {
            query = ""
            focused = false
            isSearching = false
        }

        /// The gateway you're on and how it's doing: the way to Settings, as an account's row is.
        private var foot: some View {
            HStack(spacing: 0) {
                Button(action: settings) {
                    HStack(spacing: 11) {
                        Text(verbatim: String(gatewayName.prefix(1)).uppercased())
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 36, height: 36)
                            .background(Theme.ink.opacity(0.1), in: Circle())
                            .overlay(alignment: .bottomTrailing) {
                                Circle().fill(model.link.dotColor).frame(width: 11, height: 11)
                                    .overlay { Circle().stroke(Theme.window, lineWidth: 2) }
                            }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: gatewayName)
                                .scaledFont(size: 16, weight: .medium).foregroundStyle(Theme.ink)
                            Text(verbatim: model.link.statusText)
                                .scaledFont(size: 13).foregroundStyle(Theme.secondaryInk)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 54)
                }
                .buttonStyle(PhoneRowPress(radius: 16))
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Opens Settings"))
                gear
                    .font(.system(size: 21))
                    .foregroundStyle(Theme.ink)
                    .buttonStyle(PhoneIconPress())
                    .frame(width: 50, height: 50)
                    .contentShape(Rectangle())
            }
            .padding(.horizontal, Self.margin)
            .padding(.top, 4)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }

        private var gatewayName: String {
            guard let gateway = model.activeGateway else { return String(localized: "Gateway") }
            return gateway.displayName
        }

        // MARK: - Everything

        private var destinations: some View {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(PhoneTab.allCases) { place in
                    let isHere = opened == nil && tab == place
                    Button {
                        navigate(place)
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: place.systemImage).font(.system(size: 21)).frame(width: 26)
                            Text(verbatim: place.name).scaledFont(size: 17, weight: .medium)
                            Spacer(minLength: 0)
                            if place == .bots, waiting > 0 { CountBadge(count: waiting) }
                        }
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .background(
                            isHere ? Theme.ink.opacity(0.08) : .clear,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PhoneRowPress(radius: 16))
                    .accessibilityAddTraits(isHere ? .isSelected : [])
                }
            }
            .padding(.top, 4)
        }

        private var waiting: Int { model.sidebarContacts.count { $0.activity == .needsYou } }

        @ViewBuilder private var everything: some View {
            destinations
            let chats = pinnedChats
            let shown = model.sessionSections()
            let count = chats.count + shown.pinned.count
            if count > 0 {
                let limit = expandedPins ? count : Self.pinsShown
                let byID = contactsByID
                heading("Pinned")
                ForEach(chats.prefix(limit)) { chatRow($0, byID: byID) }
                ForEach(shown.pinned.prefix(max(0, limit - chats.count))) { row($0) }
                if count > Self.pinsShown {
                    Button {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.23)) { expandedPins.toggle() }
                    } label: {
                        Text(expandedPins ? "Show Less" : "Show All")
                            .scaledFont(size: 15, weight: .medium).foregroundStyle(Theme.secondaryInk)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(PhoneRowPress(radius: 16))
                }
            }
            if let draft { draftRow(draft) }
            ForEach(PhoneSessionDay.group(shown.recent), id: \.day) { day in group(day.day.title, day.rows) }
            if shown.count == 0, draft == nil { empty }
            if !shown.archived.isEmpty { archive(shown.archived) }
            if !list.rows.isEmpty, let problem = list.problem { problemRow(problem) }
            if list.hasMore { loadMore }
        }

        private func chatRow(_ chat: Contact, byID: [Contact.ID: Contact]) -> some View {
            Button {
                open(chat.id)
            } label: {
                HStack(spacing: 14) {
                    switch chat.kind {
                    case .agent: AgentAvatar(contact: chat.withoutActivity, size: 26, showsStatus: false)
                    case .room: RoomAvatar(members: ContactList.members(of: chat, in: byID), size: 26)
                    }
                    Text(verbatim: chat.name).scaledFont(size: 16.5).lineLimit(1)
                    Spacer(minLength: 0)
                    ContactIndicator(
                        needsYou: chat.activity == .needsYou, unreadCount: chat.unreadCount,
                        isMarkedUnread: chat.isMarkedUnread)
                }
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(
                    opened == chat.id ? Theme.ink.opacity(0.08) : .clear,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PhoneRowPress(radius: 16))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: SidebarSpeech.row(chat, preview: "", stamp: nil)))
            .accessibilityAddTraits(opened == chat.id ? [.isButton, .isSelected] : .isButton)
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
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(Theme.secondaryInk)
                .padding(.horizontal, 12)
                .padding(.top, 22)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
        }

        private func row(_ row: SessionRow) -> some View {
            PhoneSessionLine(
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
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
            }
            .buttonStyle(PhoneRowPress(radius: 16))
            .padding(.top, 14)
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
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.secondaryInk)
                    .padding(.horizontal, 12)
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
                    .buttonStyle(.inkProminent)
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

    /// A session in a list: whose it is, its name, and one mark at most, or when it was last active.
    struct PhoneSessionLine: View {
        let row: SessionRow
        let bot: Contact?
        let isOpen: Bool
        let hasDraft: Bool
        /// On Home, where no heading says the day.
        var showsTime = false
        let open: () -> Void

        private var activity: Contact.Activity {
            bot?.activity == .needsYou ? .needsYou : row.isRunning ? .working : bot?.activity ?? .idle
        }
        private var unread: Int { isOpen ? 0 : bot?.unreadCount ?? 0 }

        var body: some View {
            Button(action: open) {
                HStack(spacing: 14) {
                    if let bot {
                        AgentAvatar(contact: bot.withoutActivity, size: 26, showsStatus: false)
                    }
                    Text(verbatim: TextDirection.keepingNumberSigns(row.name))
                        .scaledFont(size: 16.5, weight: unread > 0 ? .semibold : .regular)
                        .foregroundStyle(Theme.ink)
                        .naturalTextDirection()
                        .lineLimit(1, accessibility: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    mark
                }
                .padding(.horizontal, showsTime ? 14 : 12)
                .frame(minHeight: showsTime ? 52 : 46)
                .background(
                    isOpen ? Theme.ink.opacity(0.08) : .clear,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PhoneRowPress(radius: showsTime ? 0 : 16))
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
            } else if showsTime, let last = row.lastActive {
                Text(verbatim: ContactRow.stamp(for: last)).scaledFont(size: 14).foregroundStyle(Theme.secondaryInk)
            }
        }
    }
#endif
