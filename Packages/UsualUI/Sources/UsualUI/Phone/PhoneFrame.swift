#if os(iOS)
    import HermesKit
    import SwiftUI
    import UIKit

    /// The iPhone app once you're in: Home, Bots and Routines over glass tabs with search
    /// beside them, the drawer of sessions, and a chat pushed over all three. iPad keeps its
    /// split view.
    struct PhoneFrame<Bots: View, BotsMenu: View, Gear: View, Chat: View>: View {
        let model: AppModel
        /// The chat or session over the tabs; `nil` at a tab.
        let opened: Contact.ID?
        /// Something is pushed over the chat, such as its profile: a swipe from the edge goes back.
        let coversChat: Bool
        @Binding var tab: PhoneTab
        @Binding var isDrawerOpen: Bool
        /// Goes up when New Session asks for the keyboard.
        let focusAsks: Int
        let linkNote: LinkNote?
        let search: MessageSearching
        let settings: () -> Void
        let navigate: (PhoneTab) -> Void
        let open: (Contact.ID) -> Void
        let openMessage: (MessageHit) -> Void
        let close: () -> Void
        @ViewBuilder let bots: Bots
        @ViewBuilder let botsMenu: BotsMenu
        @ViewBuilder let gear: Gear
        @ViewBuilder let chat: (Contact.ID) -> Chat

        /// What the pushed page shows while it leaves.
        @State private var last: Contact.ID?
        @State private var visited: Set<PhoneTab> = []
        @State private var adding: Contact.ID?
        /// The drawer is searching, and has the whole screen.
        @State private var isSearching = false
        /// Pages whose large title has scrolled away, so the bar has it.
        @State private var scrolled: Set<PhoneTab> = []

        private var isSession: Bool { opened.map(SessionRef.isSession) ?? false }
        private var drawer: OpenDrawer {
            OpenDrawer(open: { isDrawerOpen = true }, compose: { open(SessionRef.newID) })
        }

        /// A Bot's chat goes back to its list; its rows and a message swipe, so only the edge opens
        /// the drawer over either.
        private var swipeStart: DrawerSwipe.Start {
            if opened == nil { return tab == .bots ? .edge : .anywhere }
            return isSession && !coversChat ? .edge : .nowhere
        }

        var body: some View {
            PhoneShell(isOpen: $isDrawerOpen, opensFrom: swipeStart, isWide: isSearching) {
                PhoneDrawer(
                    model: model, isOpen: isDrawerOpen, opened: opened, tab: tab, search: search,
                    isSearching: $isSearching, settings: settings, navigate: navigate, open: open,
                    openMessage: openMessage
                ) { gear }
            } page: {
                NavigationStack {
                    tabs
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { bar }
                        .navigationDestination(
                            isPresented: Binding(get: { opened != nil }, set: { if !$0 { close() } })
                        ) {
                            if let id = opened ?? last {
                                PhoneChatDestination(chat(id))
                                    .equatable()
                                    .environment(\.openDrawer, SessionRef.isSession(id) ? drawer : nil)
                            }
                        }
                }
            }
            .onChange(of: opened, initial: true) { _, opened in if let opened { last = opened } }
            // The tab a chat goes back to, changed once the chat covers it.
            .task(id: opened) {
                guard let opened else { return }
                try? await Task.sleep(for: .seconds(0.6))
                if !Task.isCancelled { tab = SessionRef.isSession(opened) ? .home : .bots }
            }
            .onChange(of: tab, initial: true) { visited.insert(tab) }
            // The other tabs are built while nothing moves, so the first tap on one only shows it.
            .task(id: opened == nil && !isDrawerOpen) {
                guard opened == nil, !isDrawerOpen else { return }
                for place in [PhoneTab.bots, .routines] where !visited.contains(place) {
                    try? await Task.sleep(for: .seconds(1.2))
                    if Task.isCancelled { return }
                    visited.insert(place)
                }
            }
            // Changes on the gateway are read while the sessions, or one of them, are on screen: Home
            // lists the recent ones.
            .onChange(of: isDrawerOpen || isSession || (tab == .home && opened == nil), initial: true) { _, shows in
                model.sessions.isShown = shows
            }
            .onDisappear { model.sessions.isShown = false }
        }

        // MARK: - The tabs

        /// Mount each tab on its first visit, or shortly after launch, then keep its draft and scroll position.
        private var tabs: some View {
            ZStack {
                if tab == .home || visited.contains(.home), let contact = model.sessionContact(for: SessionRef.newID) {
                    page(.home) {
                        PhoneHome(
                            model: model, contact: contact, thread: model.thread(for: contact),
                            isActive: tab == .home && opened == nil, focusAsks: focusAsks, open: open)
                    }
                }
                if tab == .bots || visited.contains(.bots) {
                    page(.bots) { bots.safeAreaPadding(.bottom, PhoneTabBar.room) }
                }
                if tab == .routines || visited.contains(.routines) {
                    page(.routines) {
                        PhoneRoutines(model: model, isActive: tab == .routines && opened == nil, adding: $adding)
                            .safeAreaPadding(.bottom, PhoneTabBar.room)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.pane)
            .overlay(alignment: .bottom) {
                PhoneFoot(model: model, tab: tab, active: opened == nil && !isDrawerOpen, go: go) {
                    isSearching = true
                    isDrawerOpen = true
                }
            }
        }

        private func page(_ place: PhoneTab, @ViewBuilder _ content: () -> some View) -> some View {
            content()
                .environment(\.overTabBar, true)
                .environment(
                    \.titleScrolled,
                    TitleScrolled { away in
                        guard scrolled.contains(place) != away else { return }
                        withAnimation(.smooth(duration: 0.2)) {
                            if away { scrolled.insert(place) } else { scrolled.remove(place) }
                        }
                    }
                )
                .opacity(tab == place ? 1 : 0)
                .allowsHitTesting(tab == place)
                .accessibilityHidden(tab != place)
        }

        private func go(to place: PhoneTab) {
            tab = place
            // Home is New Session's page.
            if place == .home { model.sessions.selectedID = SessionRef.newID }
        }

        // MARK: - The bar

        @ToolbarContentBuilder private var bar: some ToolbarContent {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    isDrawerOpen = true
                } label: {
                    Image(systemName: "line.3.horizontal")
                }
                .accessibilityLabel(Text("Sessions"))
            }
            ToolbarItem(placement: .principal) {
                if let linkNote {
                    // Brings its own glass, as a chat's name does.
                    LinkPill(note: linkNote, action: settings)
                } else if tab == .home {
                    PhoneBotTitle(model: model)
                } else {
                    Text(verbatim: tab.name)
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .opacity(scrolled.contains(tab) ? 1 : 0)
                        .accessibilityHidden(true)
                }
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                switch tab {
                case .home: PhoneWaitingButton(model: model)
                case .bots: botsMenu
                case .routines: PhoneNewRoutineButton(model: model, adding: $adding)
                }
            }
        }
    }

    /// The navigation host can pass the same destination back many times while installing
    /// its bars. Compare only copies of that exact value. Each real call to chat(id) gets
    /// a fresh page, even for the same ID, so new actions, searches and model changes reach
    /// the chat. This doesn't change the identity or local state of the views inside.
    private struct PhoneChatDestination<Content: View>: View, Equatable {
        @MainActor private final class Page {
            let content: Content
            init(_ content: Content) { self.content = content }
        }

        private let page: Page
        init(_ content: Content) { page = Page(content) }

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.page === rhs.page }

        var body: some View {
            page.content
        }
    }

    /// Home's title: the Bot a new session is with, and the way to another.
    private struct PhoneBotTitle: View {
        let model: AppModel

        var body: some View {
            let bots = model.contacts.filter { $0.kind == .agent }.sorted(by: Contact.rosterOrder)
            let chosen = bots.first { $0.botID == model.newSessionProfile }
            if let chosen {
                Menu {
                    Section("New session with") {
                        ForEach(bots) { bot in
                            Button {
                                if bot.id != chosen.id { model.chooseSessionBot(bot) }
                            } label: {
                                if bot.id == chosen.id {
                                    Label(bot.name, systemImage: "checkmark")
                                } else {
                                    Text(verbatim: bot.name)
                                }
                                if bot.id != chosen.id, model.hasNewSessionDraft(with: bot) { Text("Draft") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 7) {
                        AgentAvatar(contact: chosen.withoutActivity, size: 26, showsStatus: false)
                        Text(verbatim: chosen.name)
                            .scaledFont(size: 17, weight: .semibold)
                            .lineLimit(1)
                        if bots.count > 1 {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.secondaryInk)
                        }
                    }
                    .foregroundStyle(Theme.ink)
                    .padding(.leading, 9)
                    .padding(.trailing, 14)
                    .frame(maxWidth: 220, minHeight: 44)
                    .contentShape(Capsule())
                }
                .disabled(bots.count < 2)
                .phoneGlass(in: Capsule(), interactive: true)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .accessibilityLabel(Text("Bot: \(chosen.name)"))
                .accessibilityHint(Text("Chooses the Bot, with its tools and permissions, for this session"))
            }
        }
    }

    /// What waits on you, from Home. Its own view, as every chat's activity changes the count.
    private struct PhoneWaitingButton: View {
        let model: AppModel
        @Environment(\.layoutDirection) private var direction

        var body: some View {
            let count = WaitingOnYou.rows(in: model).count
            Button {
                model.requestedWaiting = true
            } label: {
                Image(systemName: "tray")
                    .foregroundStyle(count > 0 ? Theme.needsYouInk : Theme.ink)
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            CountBadge(count: count).offset(x: direction == .rightToLeft ? -9 : 9, y: -7)
                        }
                    }
            }
            .accessibilityLabel(Text("Waiting on you"))
            .accessibilityValue(count > 0 ? Text("\(count) waiting") : Text("Nothing waiting"))
        }
    }

    /// The tabs, and search beside them. Its own view, as the keyboard and every chat's activity change it: read in
    /// `PhoneFrame`, each of them ran all three tabs and the chat over them.
    private struct PhoneFoot: View {
        let model: AppModel
        let tab: PhoneTab
        let active: Bool
        let go: (PhoneTab) -> Void
        let find: () -> Void
        @State private var isKeyboardUp = false

        private var waiting: Int { model.sidebarContacts.count { $0.activity == .needsYou } }

        var body: some View {
            HStack(spacing: 10) {
                PhoneTabBar(tab: tab, waiting: waiting, choose: go)
                    .frame(maxWidth: 292)
                    .frame(height: PhoneTabBar.height)
                Button(action: find) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 23))
                        .foregroundStyle(Theme.ink)
                        .frame(width: PhoneTabBar.height, height: PhoneTabBar.height)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel(Text("Search"))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, PhoneTabBar.bottom)
            .frame(maxWidth: .infinity)
            .background(alignment: .bottom) {
                // Home's message box brings a haze of its own, which reaches down here.
                if tab != .home {
                    PhoneHaze(edge: .bottom, tint: 0.8)
                        .padding(.top, -28)
                        .ignoresSafeArea(.container, edges: .bottom)
                }
            }
            .opacity(isKeyboardUp ? 0 : 1)
            .offset(y: isKeyboardUp ? 40 : 0)
            .allowsHitTesting(!isKeyboardUp)
            // It stays put under the keys rather than riding on them.
            .ignoresSafeArea(.keyboard, edges: .bottom)
            // The chat and the search drawer own their keyboards. Avoid animating
            // the tab bar underneath either of them.
            .onChange(of: active) { _, visible in
                if !visible, isKeyboardUp { isKeyboardUp = false }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                guard active, !isKeyboardUp else { return }
                withAnimation(.smooth(duration: 0.2)) { isKeyboardUp = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                guard isKeyboardUp else { return }
                withAnimation(.smooth(duration: 0.25)) { isKeyboardUp = false }
            }
        }
    }
#endif
