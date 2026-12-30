#if os(iOS)
    import HermesKit
    import SwiftUI

    /// Sessions on iPhone: what you pinned, then the rest newest first, and the archive folded at the
    /// end. A quiet line or two a row, with one mark at most. The actions are in a row's swipes and
    /// its menu; Settings, Search and New Session are under your thumb.
    struct PhoneSessionList<Settings: View>: View {
        let model: AppModel
        /// Its tab is the one on show, so the sessions are read.
        let isShown: Bool
        @Binding var selection: Contact.ID?
        @ViewBuilder let settings: Settings

        @State private var search = ""
        @State private var renaming: SessionRow?

        private var list: SessionList { model.sessions }
        private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

        var body: some View {
            List {
                PhoneSessionSections(model: model, query: query, selection: $selection, renaming: $renaming)
            }
            .listStyle(.plain)
            .overlay {
                if model.sessionSections(matching: query).count == 0, !hasDraft || !query.isEmpty { empty }
            }
            // In a task of its own: leaving the list would cancel the read halfway.
            .refreshable { await Task { @MainActor in await list.refresh() }.value }
            .phoneInboxBar(search: $search, prompt: "Search Sessions") {
                settings
            } new: {
                Button("New Session", systemImage: "square.and.pencil") { selection = SessionRef.newID }
            }
            .renamesSession($renaming, model: model)
            .readsPhoneSessions(model, isShown: isShown)
        }

        private var hasDraft: Bool {
            !model.drafts[SessionRef.newID].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        private var tryAgain: some View {
            Button("Try Again") { Task { await list.refresh() } }
                .buttonStyle(.bordered)
                .disabled(list.isLoading)
        }

        @ViewBuilder private var empty: some View {
            if !query.isEmpty {
                ContentUnavailableView(
                    "No Matching Sessions", systemImage: "magnifyingglass",
                    description: list.hasMore ? Text("Only the sessions loaded so far were searched.") : nil
                )
                // Load Older Sessions stays in reach under it.
                .allowsHitTesting(false)
            } else if let problem = list.problem {
                ContentUnavailableView {
                    Text("Couldn't Load Sessions")
                } description: {
                    Text(verbatim: problem)
                } actions: {
                    tryAgain
                }
            } else if list.isLoading {
                ProgressView().accessibilityLabel(Text("Loading sessions"))
            } else {
                ContentUnavailableView {
                    Text("No Sessions Yet")
                } description: {
                    list.hasLoaded
                        ? Text("The ones you start show here.")
                        : Text("Sessions show here once you're connected.")
                }
                .allowsHitTesting(false)
            }
        }
    }

    /// The sessions as sections of a list of their own.
    struct PhoneSessionSections: View {
        let model: AppModel
        let query: String
        @Binding var selection: Contact.ID?
        @Binding var renaming: SessionRow?

        @State private var showsArchive = false

        private var list: SessionList { model.sessions }

        var body: some View {
            let shown = model.sessionSections(matching: query)
            if query.isEmpty, let draft { draftRow(draft) }
            if !shown.pinned.isEmpty {
                Section("Pinned") { ForEach(shown.pinned) { row($0) } }
            }
            if !shown.recent.isEmpty {
                Section("Recent") { ForEach(shown.recent) { row($0) } }
            }
            if !shown.archived.isEmpty { archive(shown.archived) }
            if !list.rows.isEmpty, let problem = list.problem { problemRow(problem) }
            if list.hasMore { loadMore }
        }

        /// Then every session is with it, and its name says nothing.
        private var hasOneBot: Bool { model.contacts.count(where: { $0.kind == .agent }) == 1 }

        // MARK: - Rows

        private func row(_ row: SessionRow) -> some View {
            let contact = model.sessionContact(for: row.id)
            let isSelected = selection == row.id
            let actions = actions(row)
            return Button {
                selection = row.id
            } label: {
                PhoneSessionRow(
                    row: row, bot: hasOneBot ? nil : contact?.name ?? row.ref.profile,
                    activity: contact?.activity == .needsYou
                        ? .needsYou : row.isRunning ? .working : contact?.activity ?? .idle,
                    unread: isSelected ? 0 : contact?.unreadCount ?? 0,
                    hasDraft: !model.drafts[row.id].isEmpty)
            }
            .modifier(PhoneSessionRowLook(isSelected: isSelected))
            .selectionDisabled()
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .contextMenu {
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
        }

        private func actions(_ row: SessionRow) -> PhoneSessionActions {
            PhoneSessionActions(model: model, row: row, renaming: $renaming)
        }

        /// New Session's unsent words.
        private var draft: String? {
            let words = model.drafts[SessionRef.newID].trimmingCharacters(in: .whitespacesAndNewlines)
            return words.isEmpty ? nil : words
        }

        private func draftRow(_ words: String) -> some View {
            Button {
                selection = SessionRef.newID
            } label: {
                PhoneSessionLines(title: words, detail: String(localized: "Draft"))
            }
            .listRowSeparator(.hidden)
            .accessibilityLabel(Text("New Session, draft: \(words)"))
        }

        /// Folded until you open it; a search shows its matches at once.
        private func archive(_ rows: [SessionRow]) -> some View {
            let isOpen = showsArchive || !query.isEmpty
            return Section {
                if isOpen { ForEach(rows) { row($0) } }
            } header: {
                Button {
                    withAnimation(.smooth(duration: 0.25)) { showsArchive.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("Archived")
                        Spacer(minLength: 0)
                        Text(rows.count, format: .number).monospacedDigit()
                        Image(systemName: isOpen ? "chevron.down" : "chevron.forward").imageScale(.small)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.clickable)
                .disabled(!query.isEmpty)
                .accessibilityLabel(Text("Archived, \(rows.count) sessions"))
                .accessibilityValue(isOpen ? Text("Expanded") : Text("Collapsed"))
            }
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
            .listRowSeparator(.hidden)
        }

        private func problemRow(_ problem: String) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: problem).foregroundStyle(Theme.secondaryInk)
                tryAgain
            }
            .scaledFont(size: 15)
            .listRowSeparator(.hidden)
        }

        private var tryAgain: some View {
            Button("Try Again") { Task { await list.refresh() } }
                .buttonStyle(.bordered)
                .disabled(list.isLoading)
        }
    }

    /// What can be done to a session, for its menu and its swipes.
    @MainActor struct PhoneSessionActions {
        let model: AppModel
        let row: SessionRow
        let renaming: Binding<SessionRow?>

        var rename: some View {
            Button("Rename", systemImage: "pencil") { renaming.wrappedValue = row }
        }

        var pin: some View {
            Button(row.isPinned ? "Unpin" : "Pin", systemImage: row.isPinned ? "pin.slash" : "pin") {
                withAnimation(.smooth(duration: 0.25)) { model.sessionMarks.setPinned(!row.isPinned, row.id) }
            }
        }

        var archive: some View {
            Button(
                row.isArchived ? "Restore" : "Archive",
                systemImage: row.isArchived ? "arrow.uturn.backward" : "archivebox"
            ) {
                withAnimation(.smooth(duration: 0.25)) { model.sessionMarks.setArchived(!row.isArchived, row.id) }
            }
        }
    }

    private struct PhoneSessionRowLook: ViewModifier {
        let isSelected: Bool
        @Environment(\.horizontalSizeClass) private var sizeClass

        func body(content: Content) -> some View {
            content
                .listRowSeparator(.hidden)
                // Beside its chat on iPad; on iPhone the open session covers the list.
                .listRowBackground(isSelected && sizeClass == .regular ? Theme.selection : nil)
        }
    }

    private struct SessionRename: ViewModifier {
        @Binding var renaming: SessionRow?
        let model: AppModel
        @State private var name = ""

        func body(content: Content) -> some View {
            content
                .onChange(of: renaming?.id) { if let renaming { name = renaming.name } }
                .alert(
                    "Rename Session",
                    isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                    presenting: renaming
                ) { row in
                    TextField("Session name", text: $name).textInputTint()
                    Button("Cancel", role: .cancel) {}
                    Button("Rename") {
                        // Left as it was isn't a name of yours: Hermes may still give it a better one.
                        if name != row.name { model.sessionMarks.rename(row.id, to: name) }
                    }
                } message: { _ in
                    Text("The name shows only on this device. Leave it empty to use the session's own.")
                }
        }
    }

    private struct ReadsPhoneSessions: ViewModifier {
        let model: AppModel
        let isShown: Bool
        @Environment(\.gatewayOnline) private var isOnline

        /// The Bots whose sessions can be read now.
        private var readable: Set<Contact.ID> {
            isOnline ? Set(model.contacts.filter { $0.kind == .agent }.map(\.id)) : []
        }

        func body(content: Content) -> some View {
            // Again when you come back to them, the gateway is back, or its Bots change.
            content.onChange(of: isShown ? readable : [], initial: true) { _, bots in
                if !bots.isEmpty { Task { await model.sessions.refresh() } }
            }
        }
    }

    extension View {
        func renamesSession(_ renaming: Binding<SessionRow?>, model: AppModel) -> some View {
            modifier(SessionRename(renaming: renaming, model: model))
        }

        /// Reads the gateway's sessions while they show.
        func readsPhoneSessions(_ model: AppModel, isShown: Bool) -> some View {
            modifier(ReadsPhoneSessions(model: model, isShown: isShown))
        }
    }

    /// Its name, then what it's doing and which Bot it's with, where there's any of that to say.
    private struct PhoneSessionRow: View {
        let row: SessionRow
        let bot: String?
        let activity: Contact.Activity
        let unread: Int
        let hasDraft: Bool

        var body: some View {
            HStack(spacing: 12) {
                PhoneSessionLines(
                    title: row.name,
                    detail: [state, bot].compactMap(\.self).joined(separator: " · "), isUnread: unread > 0)
                mark.accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(unread > 0 ? Text("\(unread) unread") : Text(verbatim: ""))
        }

        private var state: String? {
            switch activity {
            case .needsYou: String(localized: "Waiting for you")
            case .working: String(localized: "Working")
            case .idle: hasDraft ? String(localized: "Draft") : nil
            }
        }

        @ViewBuilder private var mark: some View {
            if activity == .needsYou {
                NeedsYouDot()
            } else if unread > 0 {
                ContactIndicator(needsYou: false, unreadCount: unread)
            } else if activity == .working {
                ProgressView().controlSize(.small)
            }
        }
    }

    private struct PhoneSessionLines: View {
        let title: String
        let detail: String
        var isUnread = false

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: TextDirection.keepingNumberSigns(title))
                    .scaledFont(size: 17, weight: isUnread ? .semibold : .regular)
                    .foregroundStyle(Theme.ink)
                    .naturalTextDirection()
                    .lineLimit(1, accessibility: 3)
                if !detail.isEmpty {
                    Text(verbatim: detail)
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.secondaryInk)
                        .lineLimit(1, accessibility: 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
    }

    // MARK: - The bar

    extension View {
        /// Settings, Search and New at the bottom of a tab's list, over the tab bar or the keyboard.
        func phoneInboxBar(
            search: Binding<String>, prompt: LocalizedStringKey, @ViewBuilder settings: () -> some View,
            @ViewBuilder new: () -> some View
        ) -> some View {
            let bar = PhoneInboxBar(search: search, prompt: prompt, settings: settings(), new: new())
            return scrollDismissesKeyboard(.immediately)
                .safeAreaBar(edge: .bottom, spacing: 0) { bar }
        }
    }

    /// While you search, the field has the bar to itself, with a way out in New's place.
    private struct PhoneInboxBar<Settings: View, New: View>: View {
        @Binding var search: String
        let prompt: LocalizedStringKey
        let settings: Settings
        let new: New
        @FocusState private var isFocused: Bool

        var body: some View {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    if !isFocused { settings.buttonStyle(PhoneBarButton()) }
                    field
                    if isFocused || !search.isEmpty {
                        Button("Close Search", systemImage: "xmark") {
                            search = ""
                            isFocused = false
                        }
                        .buttonStyle(PhoneBarButton())
                    } else {
                        new
                            .menuStyle(.button)
                            .buttonStyle(PhoneBarButton(isProminent: true))
                    }
                }
                .labelStyle(.iconOnly)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }

        private var field: some View {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.secondaryInk)
                    .accessibilityHidden(true)
                TextField(prompt, text: $search)
                    .textInputTint()
                    .focused($isFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .foregroundStyle(Theme.ink)
            }
            .scaledFont(size: 16)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: PhoneBarButton.size)
            .contentShape(Capsule())
            .onTapGesture { isFocused = true }
            .glassEffect(.regular.interactive(), in: Capsule())
        }
    }

    private struct PhoneBarButton: ButtonStyle {
        static let size: CGFloat = 48
        var isProminent = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(isProminent ? Theme.primaryInk : Theme.ink)
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
                .glassEffect(
                    isProminent ? .regular.tint(Theme.primary).interactive() : .regular.interactive(), in: Circle())
        }
    }
#endif
