#if os(iOS)
    import HermesKit
    import SwiftUI

    /// The Routines tab: every Bot's in one place. What runs now, then the coming week day by day,
    /// then each routine with its switch; or the Inbox of what they brought back.
    struct PhoneRoutines: View {
        let model: AppModel
        /// The tab is on screen, so the lists are kept fresh.
        let isActive: Bool
        /// A Bot chosen from the `+` in the bar, whose new routine to write.
        @Binding var adding: Contact.ID?

        @AppStorage(AllRoutinesView.Mode.key) private var mode = AllRoutinesView.Mode.list
        @State private var page: OpenRoutine?
        @Environment(\.gatewayOnline) private var isOnline

        private var showsInbox: Bool { mode == .inbox && model.inbox.isAvailable }

        var body: some View {
            let groups = RoutineGroup.ordered(model.routineGroups)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    PhonePageTitle(tab: .routines).padding(.leading, 4)
                    if model.inbox.isAvailable { picker }
                    if !isOnline {
                        Label("Offline. These may be out of date.", systemImage: "wifi.slash")
                            .scaledFont(size: 14)
                            .foregroundStyle(Theme.secondaryInk)
                            .padding(.top, 12)
                    }
                    if showsInbox { inbox(groups) } else { upcoming(groups) }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .animation(.smooth(duration: 0.25), value: showsInbox)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .softScrollEdges()
            .task(id: isActive ? groups.map(\.id) : []) {
                if isActive { await RoutineRefresh.keep(groups.map(\.list), templates: false) }
            }
            .task(id: isActive) {
                // Every 30 seconds while it shows: a result filed, or read on another device.
                while isActive, !Task.isCancelled {
                    await model.refreshInbox()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            .onChange(of: adding) { _, bot in
                guard let bot else { return }
                page = OpenRoutine(contactID: bot, page: .new)
                adding = nil
            }
            .sheet(item: $page) { open in
                if let group = groups.first(where: { $0.id == open.contactID }) {
                    RoutinePage(sheet: open.page, list: group.list, agentName: group.contact.name) { page = nil }
                        .environment(\.fileOwner, FileOwner(profile: group.list.profile, session: nil))
                        .sheetPictureViewer(library: LibraryReading(model))
                }
            }
            .sheet(item: opened) { chat in
                let name = groups.first { $0.list.profile == chat.result.profile }?.contact.name
                InboxResultView(chat: chat, agentName: name ?? chat.result.profile) { model.inbox.close() }
                    .environment(\.fileOwner, FileOwner(profile: chat.result.profile, session: chat.result.sessionID))
                    .sheetPictureViewer(library: LibraryReading(model))
            }
        }

        private var opened: Binding<InboxChat?> {
            Binding(get: { model.inbox.chat }, set: { if $0 == nil { model.inbox.close() } })
        }

        private var picker: some View {
            Picker("Show", selection: Binding(get: { showsInbox }, set: { mode = $0 ? .inbox : .list })) {
                Text("Upcoming").tag(false)
                let unread = model.inbox.unreadCount
                (unread > 0 ? Text("Inbox (\(unread))") : Text("Inbox")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            .padding(.top, 14)
            .sensoryFeedback(.selection, trigger: showsInbox)
        }

        // MARK: - Upcoming

        @ViewBuilder private func upcoming(_ groups: [RoutineGroup]) -> some View {
            let all = groups.flatMap { group in group.ordered.map { (group: group, routine: $0) } }
            let running = all.filter { $0.group.list.isRunning($0.routine) }
            if all.isEmpty {
                empty(groups)
            } else {
                ForEach(running, id: \.routine.id) { item in runningCard(item.routine, item.group) }
                ForEach(RoutineWeekView.days(groups).filter { !$0.entries.isEmpty }, id: \.start) { day in
                    heading(Text(verbatim: RoutineWeekView.title(day.start)))
                    // A routine is there once a day: under the same ID, one of the rows stayed blank.
                    PhoneCard(ruleInset: 60) {
                        ForEach(day.entries.map { DayEntry(day: day.start, entry: $0) }) { entryRow($0.entry) }
                    }
                }
                heading(Text("All routines"))
                PhoneCard(ruleInset: 60) {
                    ForEach(all, id: \.routine.id) { item in switchRow(item.routine, item.group) }
                }
                ForEach(groups) { group in
                    if let problem = group.list.problem {
                        Text(verbatim: problem).scaledFont(size: 14).foregroundStyle(Theme.danger).padding(.top, 8)
                    }
                }
            }
        }

        private struct DayEntry: Identifiable {
            let day: Date
            let entry: RoutineWeekView.Entry
            var id: String { "\(day.timeIntervalSinceReferenceDate) \(entry.id)" }
        }

        private func heading(_ title: Text) -> some View {
            title
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.secondaryInk)
                .padding(.leading, 16)
                .padding(.top, 26)
                .padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
        }

        private func show(_ routine: Routine, _ group: RoutineGroup) {
            page = OpenRoutine(contactID: group.id, page: .routine(routine.id))
        }

        private func runningCard(_ routine: Routine, _ group: RoutineGroup) -> some View {
            HStack(spacing: 12) {
                Button {
                    show(routine, group)
                } label: {
                    HStack(spacing: 12) {
                        AgentAvatar(contact: group.contact.withoutActivity, size: 38).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: routine.title(in: group.list.profile))
                                .scaledFont(size: 17, weight: .medium)
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1, accessibility: 3)
                            Text("\(group.contact.name) is running it now")
                                .scaledFont(size: 14)
                                .foregroundStyle(Theme.secondaryInk)
                                .lineLimit(1, accessibility: 2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                let isStopping = group.list.stopping.contains(routine.id)
                Button {
                    group.list.stop(routine)
                } label: {
                    Text(isStopping ? "Stopping…" : "Stop")
                        .scaledFont(size: 15, weight: .medium)
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .background(Theme.ink.opacity(0.1), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PhoneIconPress())
                .disabled(isStopping || !isOnline)
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.groupRadius, style: .continuous).strokeBorder(Theme.hairline)
            }
            .padding(.top, 16)
        }

        private func entryRow(_ entry: RoutineWeekView.Entry) -> some View {
            let failed = entry.routine.lastRunFailed || entry.routine.lastRunBlocked
            return Button {
                show(entry.routine, entry.group)
            } label: {
                HStack(spacing: 12) {
                    AgentAvatar(contact: entry.group.contact.withoutActivity, size: 34).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: entry.routine.title(in: entry.group.list.profile))
                            .scaledFont(size: 17)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(2)
                        HStack(spacing: 0) {
                            Text(verbatim: entry.group.contact.name)
                            if entry.count > 1 { Text(" · \(entry.count) times") }
                            if failed { Text(" · last run went wrong").foregroundStyle(Theme.danger) }
                        }
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.secondaryInk)
                        .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: entry.first.formatted(date: .omitted, time: .shortened))
                        .scaledFont(size: 15)
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryInk)
                        .fixedSize()
                }
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
            .buttonStyle(PhoneRowPress())
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Shows the routine"))
        }

        private func switchRow(_ routine: Routine, _ group: RoutineGroup) -> some View {
            HStack(spacing: 12) {
                Button {
                    show(routine, group)
                } label: {
                    HStack(spacing: 12) {
                        AgentAvatar(contact: group.contact.withoutActivity, size: 34).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: routine.title(in: group.list.profile))
                                .scaledFont(size: 17)
                                .foregroundStyle(Theme.ink)
                            RoutineStatus.scheduleText(for: routine, isRunning: group.list.isRunning(routine))
                                .scaledFont(size: 14)
                            if !group.list.isRunning(routine), let error = RoutineStatus.errorLine(for: routine) {
                                Text(verbatim: error).scaledFont(size: 14).foregroundStyle(Theme.danger).lineLimit(3)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Shows the routine and its runs"))
                Toggle(isOn: Binding(get: { routine.isOn }, set: { group.list.setOn($0, for: routine) })) {
                    Text(verbatim: routine.title(in: group.list.profile))
                }
                .labelsHidden()
                .toggleStyle(.systemSwitch)
                .disabled(routine.isFinished)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }

        @ViewBuilder private func empty(_ groups: [RoutineGroup]) -> some View {
            let failure = groups.lazy.compactMap { group -> String? in
                if case .failed(let message) = group.list.phase { message } else { nil }
            }.first
            Group {
                if groups.contains(where: { $0.list.phase == .loading }), isOnline {
                    ProgressView().accessibilityLabel(Text("Loading routines"))
                } else if let failure {
                    ContentUnavailableView(
                        "Couldn't Load Routines", systemImage: "exclamationmark.triangle",
                        description: Text(verbatim: failure))
                } else {
                    ContentUnavailableView(
                        "No Routines Yet", systemImage: "calendar.badge.clock",
                        description: Text("Add one with the plus, or ask a Bot in its chat."))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 140)
        }

        // MARK: - Inbox

        @ViewBuilder private func inbox(_ groups: [RoutineGroup]) -> some View {
            if model.inbox.results.isEmpty {
                Group {
                    switch model.inbox.phase {
                    case .loading where isOnline:
                        ProgressView().accessibilityLabel(Text("Loading results"))
                    case .loading:
                        ContentUnavailableView(
                            "Offline", systemImage: "wifi.slash",
                            description: Text("Results show when the gateway is back."))
                    case .failed(let message):
                        ReloadNote(title: "Couldn't load results", message: message) { await model.refreshInbox() }
                    case .ready:
                        ContentUnavailableView(
                            "Inbox Is Empty", systemImage: "tray",
                            description: Text("Results from routines that post to the Inbox show here."))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 140)
            }
            if !model.inbox.results.isEmpty {
                PhoneCard(ruleInset: 32) {
                    ForEach(model.inbox.results) { inboxRow($0, groups) }
                }
                .padding(.top, 18)
            }
        }

        private func inboxRow(_ result: InboxResult, _ groups: [RoutineGroup]) -> some View {
            Button {
                _ = model.inbox.open(result)
            } label: {
                InboxRow(result: result, contact: groups.first { $0.list.profile == result.profile }?.contact)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
            .buttonStyle(PhoneRowPress())
            .contextMenu {
                Button(
                    result.unread ? "Mark as Read" : "Mark as Unread",
                    systemImage: result.unread ? "envelope.open" : "envelope.badge"
                ) {
                    model.inbox.mark(result, read: result.unread)
                }
            }
        }
    }

    /// The bar's `+` on Routines: whose new routine. With one Bot, it opens at once.
    struct PhoneNewRoutineButton: View {
        let model: AppModel
        @Binding var adding: Contact.ID?

        var body: some View {
            let groups = model.routineGroups
            Group {
                if groups.count == 1 {
                    Button {
                        adding = groups[0].id
                    } label: {
                        Image(systemName: "plus")
                    }
                } else {
                    Menu {
                        Section("New Routine for") {
                            ForEach(groups) { group in
                                Button {
                                    adding = group.id
                                } label: {
                                    Text(verbatim: group.contact.name)
                                }
                                .disabled(group.list.phase != .ready)
                            }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .disabled(groups.isEmpty)
            .accessibilityLabel(Text("New Routine"))
        }
    }
#endif
