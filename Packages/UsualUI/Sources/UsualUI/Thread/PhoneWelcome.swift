#if os(iOS)
    import HermesKit
    import SwiftUI

    /// What New Session shows over its message box: who the session is with, and the last few
    /// conversations, a tap from going on with them. It stands on the box, near your thumb. As room
    /// goes, with the keyboard up, on a small iPhone or in large text, there are fewer to go back to
    /// and then none, so what's left is never cut.
    struct PhoneWelcome: View {
        let model: AppModel
        /// The Bot the session is with, as New Session's contact.
        let bot: Contact
        let isStarting: Bool
        /// The space between the bars.
        let room: CGFloat
        let open: (Contact.ID) -> Void

        @Environment(\.waitingEntry) private var waiting
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 64
        @ScaledMetric(relativeTo: .largeTitle) private var headingHeight: CGFloat = 176

        var body: some View {
            let recent = PhoneConversation.recent(chats: model.sidebarContacts, sessions: model.sessionRows)
            let isWaiting = (waiting?.count ?? 0) > 0
            let fits = PhoneResume.rows(
                of: recent.count + (isWaiting ? 1 : 0), in: room, heading: headingHeight, each: rowHeight)
            let shown = isStarting ? 0 : fits
            VStack(alignment: .leading, spacing: 0) {
                heading(canResume: !recent.isEmpty)
                    .padding(.horizontal, PhonePage.margin)
                if shown > 0 {
                    VStack(spacing: 0) {
                        if isWaiting, let waiting { PhoneWaitingRow(entry: waiting, hasSymbol: false) }
                        ForEach(recent.prefix(shown - (isWaiting ? 1 : 0))) { conversation in
                            PhoneRule().padding(.horizontal, PhonePage.washInset)
                            PhoneResumeRow(model: model, conversation: conversation) { open(conversation.id) }
                        }
                    }
                    .padding(.horizontal, PhonePage.margin - PhonePage.washInset)
                    .padding(.top, 18)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: shown)
        }

        private func heading(canResume: Bool) -> some View {
            VStack(alignment: .leading, spacing: 14) {
                AgentAvatar(contact: bot, size: 72, showsStatus: false)
                    .environment(\.ioLook, isStarting ? .thinking : nil)
                Text(canResume ? "Where were we?" : "What are you working on?")
                    .scaledFont(size: 34, weight: .semibold, design: .serif)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    // Its session is being made: the face says so, and there's nothing to ask.
                    .opacity(isStarting ? 0 : 1)
                if !canResume, !isStarting {
                    Text("Write below to start a session with \(bot.name). It keeps apart from your chat with it.")
                        .scaledFont(size: 17)
                        .foregroundStyle(Theme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// One conversation to go back to, in words alone: the page has a face already.
    private struct PhoneResumeRow: View {
        let model: AppModel
        let conversation: PhoneConversation
        let open: () -> Void
        @Environment(\.drafts) private var drafts
        @Environment(\.pushSettings) private var push

        var body: some View {
            let facts = facts
            Button(action: open) {
                PhoneConversationRow(facts: facts) {}
            }
            .buttonStyle(PhoneRowStyle())
            .accessibilityLabel(Text(verbatim: facts.spoken))
            .accessibilityHint(Text("Opens it where you left off"))
        }

        private var facts: PhoneRowFacts {
            let draft = PhoneRowFacts.oneLine(drafts?[conversation.id])
            switch conversation {
            case .chat(let contact):
                return PhoneRowFacts(contact, isMuted: push?.isQuiet(contact.id) == true, draft: draft)
            case .session(let row):
                let contact = model.sessionContact(for: row.id)
                return PhoneRowFacts(
                    row, contact: contact,
                    bot: String(localized: "Session with \(contact?.name ?? row.ref.profile)"), draft: draft)
            }
        }
    }

    /// Which Bot a new session is with, where a chat has its name. With one Bot it's only the name.
    struct PhoneSessionBotMenu: View {
        let model: AppModel
        let contact: Contact
        let isStarting: Bool
        /// The link's trouble, once it has lasted a moment.
        @State private var note: LinkNote?
        @Environment(\.linkStatus) private var linkStatus
        @Environment(\.namePillRoom) private var room

        private var bots: [Contact] {
            model.contacts.filter { $0.kind == .agent }.sorted(by: Contact.rosterOrder)
        }

        var body: some View {
            let bots = bots
            Group {
                if bots.count > 1 {
                    Menu {
                        Picker("Start With", selection: choice(among: bots)) {
                            ForEach(bots) { bot in
                                row(bot).tag(Self.profile(bot))
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        name(choosable: true)
                    }
                    .buttonStyle(.clickable)
                    .disabled(isStarting)
                    .accessibilityLabel(Text("New session with \(contact.name)"))
                    .accessibilityValue(note.map { Text($0.text) } ?? Text(verbatim: ""))
                    .accessibilityHint(Text("Chooses the Bot, with its tools and permissions"))
                } else {
                    name(choosable: false).accessibilityElement(children: .combine)
                }
            }
            .delayedLinkNote(linkStatus.note(), into: $note)
            // As the chats' own names, which share the bar with fixed buttons (`NamePill`).
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }

        /// Each Bot keeps its own unsent words and files. The model is the message box's to say.
        @ViewBuilder private func row(_ bot: Contact) -> some View {
            Text(verbatim: bot.name)
            if Self.profile(bot) != model.newSessionProfile, model.hasNewSessionDraft(with: bot) {
                Text("Draft")
            } else if let role = bot.role, !role.isEmpty {
                Text(verbatim: role)
            }
        }

        private func choice(among bots: [Contact]) -> Binding<String> {
            Binding(
                get: { model.newSessionProfile },
                set: { profile in
                    guard profile != model.newSessionProfile,
                        let bot = bots.first(where: { Self.profile($0) == profile })
                    else { return }
                    model.chooseSessionBot(bot)
                })
        }

        /// Set as a chat's name is, on the page with nothing around it. The line under it tells this
        /// page from the Bot's own chat, or says the link is down.
        private func name(choosable: Bool) -> some View {
            UpToWidth(maximum: room ?? .infinity) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(verbatim: contact.name)
                            .scaledFont(size: 18, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                        if choosable {
                            Image(systemName: "chevron.down")
                                .scaledFont(size: 12, weight: .bold)
                                .foregroundStyle(Theme.secondaryInk)
                                .accessibilityHidden(true)
                        }
                    }
                    if let note {
                        LinkNoteLine(note: note, size: 13)
                    } else {
                        Text("New session").scaledFont(size: 13).foregroundStyle(Theme.secondaryInk)
                    }
                }
                .lineLimit(1)
                .padding(.trailing, 8)
                .zoomedFrame(height: 44)
            }
            .contentShape(Rectangle())
        }

        private static func profile(_ bot: Contact) -> String { bot.details?.profile ?? bot.id }
    }

    /// Opens the sidebar in its search, from New Session's bar.
    struct PhoneSearchButton: View {
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.clickable)
            .accessibilityLabel(Text("Search"))
            .accessibilityHint(Text("Looks through chats, sessions and messages"))
        }
    }

    /// Shown while there's nothing to write to yet: the gateway hasn't answered, or has no Bots.
    struct PhoneWaiting: View {
        let text: String
        let tryAgain: (() -> Void)?

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                IoMark(look: .away).frame(width: 72, height: 72)
                Text(verbatim: text)
                    .scaledFont(size: 24, weight: .semibold, design: .serif)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let tryAgain {
                    Button("Try Again", action: tryAgain).buttonStyle(PhonePrimaryStyle()).padding(.top, 6)
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(.horizontal, PhonePage.margin)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .paneChrome()
        }
    }
#endif
