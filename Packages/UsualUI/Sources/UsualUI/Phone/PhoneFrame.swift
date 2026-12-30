#if os(iOS)
    import HermesKit
    import SwiftUI
    import UIKit

    /// The iPhone app once you're in: Home, Bots and Routines under three icons, the drawer of
    /// sessions beside them, and a chat pushed over all three. iPad keeps its split view.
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
        @Binding var query: String
        let search: MessageSearching
        let settings: () -> Void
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
        @State private var isKeyboardUp = false

        private var isSession: Bool { opened.map(SessionRef.isSession) ?? false }
        private var drawer: OpenDrawer {
            OpenDrawer(open: { isDrawerOpen = true }, compose: { open(SessionRef.newID) })
        }

        var body: some View {
            PhoneShell(isOpen: $isDrawerOpen, opensBySwipe: opened == nil || isSession && !coversChat) {
                PhoneDrawer(
                    model: model, isOpen: isDrawerOpen, opened: opened, query: $query, search: search,
                    settings: settings, open: open, openMessage: openMessage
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
                                chat(id).environment(\.openDrawer, SessionRef.isSession(id) ? drawer : nil)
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
            // Changes on the gateway are read while the sessions, or one of them, are on screen.
            .onChange(of: isDrawerOpen || isSession, initial: true) { _, shows in model.sessions.isShown = shows }
            .onDisappear { model.sessions.isShown = false }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                withAnimation(.smooth(duration: 0.2)) { isKeyboardUp = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(.smooth(duration: 0.25)) { isKeyboardUp = false }
            }
        }

        // MARK: - The tabs

        /// Mount each tab on its first visit, then keep its draft and scroll position.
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
            .overlay(alignment: .bottom) { foot }
        }

        private func page(_ place: PhoneTab, @ViewBuilder _ content: () -> some View) -> some View {
            content()
                .environment(\.overTabBar, true)
                .opacity(tab == place ? 1 : 0)
                .allowsHitTesting(tab == place)
                .accessibilityHidden(tab != place)
        }

        private var foot: some View {
            PhoneTabBar(tab: Binding(get: { tab }, set: go), waiting: waiting)
                .padding(.bottom, PhoneTabBar.bottom)
                .frame(maxWidth: .infinity)
                .background(alignment: .bottom) {
                    // Home's message box brings a haze of its own, which reaches down here.
                    if tab != .home {
                        PhoneHaze(edge: .bottom, tint: 0.98, reach: 0.6)
                            .padding(.top, -52)
                            .ignoresSafeArea(.container, edges: .bottom)
                    }
                }
                .opacity(isKeyboardUp ? 0 : 1)
                .allowsHitTesting(!isKeyboardUp)
                // It stays put under the keys rather than riding on them.
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }

        private var waiting: Int { model.sidebarContacts.count { $0.activity == .needsYou } }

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
                } else if tab != .home {
                    Text(tab.title)
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                switch tab {
                case .home: callButton
                case .bots: botsMenu
                case .routines: PhoneNewRoutineButton(model: model, adding: $adding)
                }
            }
        }

        /// A voice call with the Bot Home's box is set to, in its own chat.
        @ViewBuilder private var callButton: some View {
            if let session = model.sessionContact(for: SessionRef.newID) {
                let bot = model.owner(of: session)
                Button {
                    model.thread(for: bot).callRequestedAt = .now
                    open(bot.id)
                } label: {
                    Image(systemName: "waveform")
                }
                .disabled(!model.link.isOnline || bot.id == session.id)
                .accessibilityLabel(Text("Call \(bot.name)"))
            }
        }
    }
#endif
