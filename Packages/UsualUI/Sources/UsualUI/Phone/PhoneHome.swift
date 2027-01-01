#if os(iOS)
    import HermesKit
    import SwiftUI

    /// Home: a box that starts a new session with the Bot you choose, over what waits on you and the
    /// sessions you were last in. Nothing is made on the gateway until the first message goes
    /// (`AppModel.startSession`); then `open` is told the new session. On iPad it's New Session.
    struct PhoneHome: View {
        let model: AppModel
        /// The draft session's contact (`SessionRef.newID`), as `AppModel.sessionContact` gives it.
        let contact: Contact
        let thread: ChatThread
        /// Home is what's on screen: iPhone keeps it under the other tabs and the chats.
        let isActive: Bool
        /// Goes up when New Session asks for the keyboard.
        var focusAsks = 0
        let open: (Contact.ID) -> Void

        @State private var attachmentNotice: AttachmentNotice?
        @State private var editing: TranscriptItem.ID?
        /// A message sent from this page is starting a session: one made while something covered the
        /// page opens when it's back.
        @State private var awaitsSession = false
        @Environment(\.drafts) private var drafts
        @Environment(\.overTabBar) private var overTabBar

        private var isStarting: Bool { thread.phase != .ready }
        private var settings: StartSettings { model.startSettings(for: model.newSessionProfile) }

        var body: some View {
            page
                // Asked once the session is made, before its first message goes.
                .alert(
                    "Switch to \(ModelControls.short(settings.confirming?.model ?? ""))?",
                    // The buttons answer: the system can put the alert away before it tells them.
                    isPresented: Binding(get: { settings.confirming != nil }, set: { _ in }),
                    presenting: settings.confirming
                ) { [settings] _ in
                    Button("Switch") { settings.answerConfirmation(true) }
                    Button("Don't Switch", role: .cancel) { settings.answerConfirmation(false) }
                } message: { asked in
                    Text(verbatim: asked.message)
                }
                // The Bot's models, read before there's a session, and again when the link is back.
                .task(id: catalogOwner) { await settings.load() }
                .onChange(of: isActive, initial: true) { _, active in
                    if active { arrive() } else { leave() }
                }
                .onDisappear { leave() }
        }

        private var catalogOwner: [String] {
            [
                model.activeGateway.map { "\($0.id)" } ?? "", model.newSessionProfile,
                "\(model.link.isOnline)",
            ]
        }

        private var page: some View {
            scene
                .chatBars(chat: contact.id, hasHeader: false) {
                    EmptyView()
                } bottom: {
                    VStack(spacing: 0) {
                        status
                        composer
                    }
                    .inConversationColumn(margin: ThreadPane.composerMargin)
                    .animation(.smooth(duration: 0.2), value: isStarting)
                }
                .paneChrome()
                // Also when the Bot changes by itself, as when it's removed: its words wait for it.
                .onChange(of: draftOwner, initial: true) { model.settleNewSessionDraft() }
                .onChange(of: files.wrappedValue.isEmpty) { _, isEmpty in
                    if !isEmpty { model.sessions.keepNewSessionOpen() }
                }
                .onChange(of: isStarting) { _, starting in
                    if starting {
                        awaitsSession = true
                    } else if model.sessions.selectedID == SessionRef.newID {
                        // It couldn't be made. The message is back in the box.
                        awaitsSession = false
                    }
                }
                // The model chooses the session it made, if New Session is still the one chosen.
                .onChange(of: model.sessions.selectedID) { if awaitsSession { openMadeSession() } }
                .onChange(of: problem) { _, problem in
                    if let problem { AccessibilityNotification.Announcement(problem).post() }
                }
        }

        private func arrive() {
            model.sessions.asksAboutModels = true
            // Back from something that covered the page while the session was made.
            if awaitsSession, !isStarting, openMadeSession() { return }
            awaitsSession = isStarting
            if model.sessions.selectedID != SessionRef.newID {
                model.sessions.selectedID = SessionRef.newID
            } else {
                // The session open last time mustn't take this page's place.
                model.sessions.keepNewSessionOpen()
            }
        }

        private func leave() {
            model.sessions.asksAboutModels = false
            // Nobody is here to say yes: the message waits in the session it was for.
            settings.answerConfirmation(false)
        }

        /// Opens the session the first message made, and only from this page: nothing else chooses one
        /// while it shows.
        @discardableResult private func openMadeSession() -> Bool {
            let id = model.sessions.selectedID
            guard isActive, SessionRef(id: id) != nil else { return false }
            awaitsSession = false
            open(id)
            return true
        }

        // MARK: - What waits on you

        private var scene: some View {
            GeometryReader { space in
                ScrollView {
                    PhoneGreeting(
                        model: model, botName: contact.name, isStarting: isStarting, isActive: isActive,
                        // With the keyboard up there's room for the question alone.
                        isShort: space.size.height < 430, open: open
                    )
                    .padding(.horizontal, 16)
                    .padding(.vertical, 20)
                    // The middle of what the bars and the keyboard leave.
                    .frame(maxWidth: .infinity, minHeight: space.size.height)
                }
                .scrollBounceBehavior(.always)
                .scrollDismissesKeyboard(.interactively)
                .softScrollEdges()
            }
        }

        // MARK: - The message box

        /// Not turned off while a session starts, which would drop the keyboard: it can't send
        /// meanwhile, and what you add goes along to the session (`AppModel.startSession`).
        private var composer: some View {
            Composer(
                thread: thread, chatID: contact.id, agentName: contact.name,
                attachments: files, attachmentNotice: $attachmentNotice, quotes: quotes, editing: $editing
            )
            .environment(\.chatContact, contact)
            .environment(\.phoneBoxTools, tools)
            // Another box with each Bot: its words swap, and mustn't read as a paste.
            .id(model.newSessionProfile)
        }

        private var tools: PhoneBoxTools {
            let bots = model.contacts.filter { $0.kind == .agent }.sorted(by: Contact.rosterOrder)
            let bot = bots.first { ($0.details?.profile ?? $0.id) == model.newSessionProfile }
            return PhoneBoxTools(
                model: isStarting
                    ? nil : .start(settings, botName: contact.name, saved: contact.details?.model),
                // iPhone's is the title in the bar.
                bot: overTabBar
                    ? nil
                    : bot.map { bot in
                        PhoneBotChoice(
                            bots: bots, chosen: bot, hasDraft: { model.hasNewSessionDraft(with: $0) },
                            choose: { model.chooseSessionBot($0) })
                    },
                isHome: overTabBar, startCall: overTabBar && !isStarting ? startCall : nil,
                focusAsks: focusAsks)
        }

        /// A voice call with the chosen Bot, in its own chat.
        private var startCall: (() -> Void)? {
            let bot = model.owner(of: contact)
            guard model.link.isOnline, bot.id != contact.id else { return nil }
            return {
                model.thread(for: bot).callRequestedAt = .now
                open(bot.id)
            }
        }

        /// The chosen Bot's files. One still being read when you change the Bot joins its own.
        private var files: Binding<[Attachment]> {
            let model = model
            let profile = model.newSessionProfile
            let gateway = model.activeGateway?.id
            return Binding(
                get: { model.newSessionFiles(for: profile) },
                set: { files in
                    // Another gateway's Bot can have the same name.
                    guard model.activeGateway?.id == gateway else { return }
                    model.setNewSessionFiles(files, for: profile)
                })
        }

        private var quotes: Binding<[QuotedMessage]> {
            Binding(
                get: { drafts?[quotes: contact.id].map(QuotedMessage.init) ?? [] },
                set: { drafts?[quotes: contact.id] = $0.map(\.saved) })
        }

        /// Whose words are in the box: they're put away when this changes.
        private var draftOwner: [String] {
            [
                model.activeGateway.map { "\($0.id)" } ?? "", model.newSessionProfile,
                "\(isStarting) \(model.contacts.isEmpty)",
            ]
        }

        /// That the session is starting, or why the last try didn't.
        @ViewBuilder private var status: some View {
            if isStarting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Starting the session…")
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.secondaryInk)
                }
                .padding(.bottom, 10)
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            } else if let problem {
                Text(verbatim: problem)
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.needsYouInk)
                    .naturalTextDirection()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
                    .transition(.opacity)
            }
        }

        /// Why the last try didn't start a session.
        private var problem: String? {
            guard !isStarting, case .notice(let words)? = thread.state.items.last?.content else { return nil }
            return words
        }
    }

    /// The stone and its question, the first of what waits on you, answered here, and the sessions
    /// you were last in.
    private struct PhoneGreeting: View {
        let model: AppModel
        let botName: String
        let isStarting: Bool
        /// Home is what's on screen.
        let isActive: Bool
        let isShort: Bool
        let open: (Contact.ID) -> Void
        /// iPhone's Home. iPad's New Session has the sessions in the column beside it.
        @Environment(\.overTabBar) private var overTabBar
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let waiting = WaitingOnYou.rows(in: model)
            VStack(spacing: 28) {
                VStack(spacing: 14) {
                    IoMark(look: look(waiting)).frame(width: isShort ? 44 : 60, height: isShort ? 44 : 60)
                    Text(verbatim: headline)
                        .scaledFont(size: 26, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let detail {
                        Text(verbatim: detail)
                            .scaledFont(size: 16)
                            .foregroundStyle(Theme.secondaryInk)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.link.isOnline, model.link.offersTryAgain {
                        Button("Try Again") { model.reconnect() }.buttonStyle(.glass).controlSize(.large)
                    }
                }
                .padding(.horizontal, 12)
                if !isShort {
                    VStack(spacing: 22) {
                        if let first = waiting.first {
                            PhoneWaitingCard(
                                row: first, question: question(first), more: waiting.count - 1,
                                openChat: { model.requestedContactID = $0 },
                                showAll: { model.requestedWaiting = true }
                            )
                            .id(first.id)
                            .transition(.scale(scale: 0.96).combined(with: .opacity))
                        }
                        if overTabBar {
                            PhoneRecents(
                                model: model, limit: waiting.isEmpty ? 4 : 3, isActive: isActive, open: open)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: 460)
            // It steps back while its session is made.
            .opacity(isStarting ? 0.45 : 1)
            .animation(.smooth(duration: 0.25), value: isStarting)
            .animation(.smooth(duration: 0.3), value: waiting.map(\.id))
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: isShort)
        }

        /// What a Bot asks, when it's a question that waits.
        private func question(_ row: WaitingRow.Row) -> String? {
            guard row.contact.kind == .agent else { return nil }
            return model.thread(for: row.contact).questions.first { $0.id == row.id }?.questions.first?.text
        }

        private func look(_ waiting: [WaitingRow.Row]) -> IoMark.Look {
            if !model.link.isOnline { return .away }
            return waiting.isEmpty ? .ready : .needsYou
        }

        private var headline: String {
            model.link.isOnline ? String(localized: "What should \(botName) work on?") : model.link.statusText
        }

        private var detail: String? {
            if !model.link.isOnline { return String(localized: "What you write waits here until it's back.") }
            let working = model.sidebarContacts.filter { $0.activity == .working }
            if working.count == 1 { return String(localized: "\(working[0].name) is working.") }
            if working.count > 1 { return String(localized: "\(working.count) chats are working.") }
            return nil
        }
    }

    /// The sessions you were last in, one tap from Home.
    private struct PhoneRecents: View {
        let model: AppModel
        let limit: Int
        /// Home is what's on screen.
        let isActive: Bool
        let open: (Contact.ID) -> Void

        var body: some View {
            let rows = model.sessionSections().recent.prefix(limit)
            Group {
                if !rows.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recent")
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundStyle(Theme.secondaryInk)
                            .padding(.horizontal, 16)
                            .accessibilityAddTraits(.isHeader)
                        PhoneCard(ruleInset: 54) {
                            ForEach(rows) { row in
                                PhoneSessionLine(
                                    row: row, bot: model.sessionContact(for: row.id), isOpen: false,
                                    hasDraft: !model.drafts[row.id].isEmpty, showsTime: true
                                ) { open(row.id) }
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.25), value: rows.map(\.id))
            // As Home shows, and once the gateway is back: a session made or renamed on another
            // device meanwhile was heard by nobody. Not under a chat, whose opening goes first.
            .task(id: isActive && model.link.isOnline) {
                guard isActive, model.link.isOnline else { return }
                let list = model.sessions
                if list.hasLoaded { try? await Task.sleep(for: .milliseconds(360)) }
                guard !Task.isCancelled else { return }
                // Leaving Home mustn't cut a read short, which would show as a problem.
                await Task { @MainActor in await list.refreshForDisplay() }.value
            }
        }
    }

    private struct PhoneWaitingCard: View {
        let row: WaitingRow.Row
        let question: String?
        /// How many wait besides this one.
        let more: Int
        let openChat: (Contact.ID) -> Void
        let showAll: () -> Void
        /// Offline, an answer couldn't reach the Bot, so only opening works.
        @Environment(\.gatewayOnline) private var online

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    AgentAvatar(contact: (row.avatar ?? row.contact).withoutActivity, size: 38)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: title)
                            .scaledFont(size: 16, weight: .medium)
                            .foregroundStyle(Theme.ink)
                            .naturalTextDirection()
                            .lineLimit(4)
                        if let detail {
                            Text(verbatim: detail)
                                .scaledFont(size: 14, design: isApproval ? .monospaced : .default)
                                .foregroundStyle(Theme.secondaryInk)
                                .lineLimit(3)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 10) {
                    buttons
                    if more > 0 { quiet("\(more) more", action: showAll).accessibilityLabel("\(more) more waiting") }
                }
            }
            .padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous).strokeBorder(Theme.hairline)
            }
        }

        private var title: String { question ?? row.title }
        private var detail: String? {
            question != nil
                ? (row.avatar ?? row.contact).name : isApproval ? row.detail : row.detail ?? row.contact.preview
        }

        @ViewBuilder private var buttons: some View {
            switch row.action {
            case .approve(let answer):
                quiet("Review") { openChat(row.contact.id) }
                main("Allow Once") { answer(.once) }.accessibilityHint(Text("This time only."))
            case .retry(let retry):
                quiet("Open") { openChat(row.contact.id) }
                main("Try Again", action: retry)
            case .open:
                main(question == nil ? "Open" : "Answer", needsLink: false) { openChat(row.contact.id) }
            }
        }

        private func quiet(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                label(title, ink: Theme.ink).background(Theme.ink.opacity(0.08), in: Capsule())
            }
            .buttonStyle(PhoneIconPress())
        }

        private func main(
            _ title: LocalizedStringKey, needsLink: Bool = true, action: @escaping () -> Void
        ) -> some View {
            Button(action: action) {
                label(title, ink: Theme.primaryInk).background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PhoneIconPress())
            .disabled(needsLink && !online)
        }

        private func label(_ title: LocalizedStringKey, ink: Color) -> some View {
            Text(title)
                .scaledFont(size: 16, weight: .medium)
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Capsule())
        }

        private var isApproval: Bool {
            if case .approve = row.action { return true }
            return false
        }
    }
#endif
