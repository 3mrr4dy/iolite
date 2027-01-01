import HermesKit
import SwiftUI

/// The Inbox in the Routines view: every Bot's routine results filed there, newest first, unread
/// in bold. Opening one is left to the caller, as with routines.
struct InboxList: View {
    let inbox: RoutineInbox
    let groups: [RoutineGroup]
    /// Reads every Bot's Inbox.
    let refresh: () async -> Void
    let open: (InboxResult) -> Void
    var opened: InboxResult.ID? = nil

    @Environment(\.gatewayOnline) private var isOnline

    var body: some View {
        Section {
            if inbox.results.isEmpty {
                switch inbox.phase {
                case .loading where isOnline:
                    ProfileLoading()
                case .failed(let message):
                    ReloadNote(title: "Couldn't load results", message: message, retry: refresh)
                case .loading:
                    // Not "No results": nobody has been able to look.
                    EmptyNote(
                        symbol: "wifi.slash", title: "Offline", detail: "Results show when the gateway is back.")
                case .ready:
                    EmptyNote(symbol: "tray", title: "Inbox is empty", detail: "No results yet.")
                }
            }
            ForEach(inbox.results) { result in
                Button {
                    open(result)
                } label: {
                    InboxRow(result: result, contact: contact(for: result))
                }
                .formRowOpens(isOn: opened == result.id)
                #if os(iOS)
                    .listRowBackground(opened == result.id ? Theme.ink.opacity(0.08) : nil)
                #endif
                .contextMenu { markButton(result) }
                #if os(iOS)
                    .swipeActions(edge: .leading) { markButton(result).tint(Theme.newLine) }
                #endif
            }
        } footer: {
            Text("Results from routines that post to the Inbox.")
        }
        // Every 30 seconds while it shows: a result filed, or read on another device.
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func markButton(_ result: InboxResult) -> some View {
        Button(
            result.unread ? "Mark as Read" : "Mark as Unread",
            systemImage: result.unread ? "envelope.open" : "envelope.badge"
        ) {
            inbox.mark(result, read: result.unread)
        }
    }

    private func contact(for result: InboxResult) -> Contact? {
        groups.first { $0.list.profile == result.profile }?.contact
    }
}

/// One result: the routine, its Bot, when it ran and how it went in a line. Unread in bold.
struct InboxRow: View {
    let result: InboxResult
    let contact: Contact?

    #if os(iOS)
        private static let titleSize: CGFloat = 16.5
        private static let lineSize: CGFloat = 14
    #else
        private static let titleSize: CGFloat = 14
        private static let lineSize: CGFloat = 12.5
    #endif

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(result.unread ? Theme.newLine : .clear)
                .zoomedFrame(width: 8, height: 8)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(result.routineName)
                        .scaledFont(size: Self.titleSize, weight: result.unread ? .semibold : .regular)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(result.delivered, format: .relative(presentation: .named))
                        .scaledFont(size: Self.lineSize)
                        .foregroundStyle(Theme.secondaryInk)
                        .lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if let contact {
                        AgentAvatar(contact: contact.withoutActivity, size: 14)
                            .accessibilityHidden(true)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                        Text(contact.name).fontWeight(.medium)
                    }
                    Text(result.line).lineLimit(1)
                }
                .scaledFont(size: Self.lineSize)
                .foregroundStyle(result.unread ? Theme.ink : Theme.secondaryInk)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityHint(Text("Opens the result"))
    }

    private var label: Text {
        let when = result.delivered.formatted(.relative(presentation: .named))
        let bot = contact?.name ?? result.profile
        return result.unread
            ? Text("Unread. \(result.routineName), from \(bot), \(when). \(result.line)")
            : Text("\(result.routineName), from \(bot), \(when). \(result.line)")
    }
}

/// One result in full, and a reply that carries the run on as a chat with its Bot.
struct InboxResultView: View {
    @Bindable var chat: InboxChat
    let agentName: String
    let done: () -> Void

    @FocusState private var writing: Bool
    @Environment(\.gatewayOnline) private var isOnline

    var body: some View {
        RoutineForm(
            title: Text(chat.result.routineName), action: SheetAction(title: "Done", isDefault: !writing, perform: done)
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(agentName) · \(chat.result.delivered.formatted(date: .abbreviated, time: .shortened))")
                        .scaledFont(size: 12.5)
                        .foregroundStyle(Theme.secondaryInk)
                    content
                    // Pending replies belong to the scrollable run. Keeping them in
                    // the composer can push it offscreen when the keyboard opens.
                    ForEach(chat.undelivered) { UndeliveredNote(chat: chat, item: $0) }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .safeAreaInset(edge: .bottom, spacing: 0) { replyBar }
        }
        .routineSheetFrame(height: 600)
        .task(id: chat.result.id) { await chat.load() }
        .onChange(of: isOnline) { _, online in
            if online { Task { await chat.catchUp() } }
        }
    }

    @ViewBuilder private var content: some View {
        switch chat.phase {
        case .loading:
            RowsLoading().padding(.vertical, 20)
        case .failed(let message):
            ReloadNote(title: "Couldn't load this result", message: message) { await chat.load() }
        case .ready:
            ForEach(chat.state.items) { item in
                ItemView(item: item, agentName: agentName)
            }
            if chat.state.isRunning {
                if chat.state.draft.isEmpty {
                    Label("\(agentName) is replying…", systemImage: "ellipsis")
                        .scaledFont(size: 13)
                        .foregroundStyle(Theme.secondaryInk)
                } else {
                    SplitReply(text: chat.state.draft)
                }
            }
        }
    }

    private var replyBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem = chat.problem ?? chat.reloadProblem {
                ProblemNote(problem)
                    .scaledFont(size: 12.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Reply", text: $chat.draft, prompt: Text(prompt), axis: .vertical)
                    .lineLimit(1...5)
                    .textInputTint()
                    .focused($writing)
                    #if os(macOS)
                        .formField()
                    #else
                        .textFieldStyle(.roundedBorder)
                    #endif
                    .disabled(!chat.canWrite || !isOnline)
                    .onSubmit(send)
                Button("Send", systemImage: "arrow.up.circle.fill") { send() }
                    .labelStyle(.iconOnly)
                    #if os(macOS)
                        .scaledFont(size: 26)
                        .buttonStyle(.clickable)
                        // On the middle of a one-line reply's box.
                        .padding(.bottom, 4)
                    #else
                        .scaledFont(size: 24)
                        .buttonStyle(.clickable(.borderless))
                        .frame(minWidth: 44, minHeight: 44)
                    #endif
                    .foregroundStyle(Theme.ink)
                    .disabled(!canSend)
                    .tip("Send")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.window)
        .overlay(alignment: .top) { DesktopRuleLine() }
    }

    private var prompt: String {
        if !isOnline { return String(localized: "Offline. Reply when the gateway is back.") }
        if chat.result.running { return String(localized: "Still running. Reply when it's done.") }
        return String(localized: "Reply to continue with \(agentName)")
    }

    private var canSend: Bool {
        chat.canReply && isOnline && !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }
        Task { await chat.send() }
    }
}

/// A reply that isn't in the run: turned down, or never answered for. Nothing is sent until you
/// press Send.
private struct UndeliveredNote: View {
    let chat: InboxChat
    let item: UndeliveredReply

    @Environment(\.gatewayOnline) private var isOnline

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let failure = item.failure {
                Text(failure)
            } else {
                Text("The gateway didn't confirm this reply.")
            }
            Text(item.text)
                .lineLimit(3)
                .foregroundStyle(Theme.secondaryInk)
            if item.failure == nil {
                Text(
                    isOnline
                        ? "It may still have arrived. Check above before you send it again."
                        : "iolite looks for it once you're connected. It won't be sent again by itself."
                )
                .foregroundStyle(Theme.secondaryInk)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { actions }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 4) { actions }
            }
            .buttonStyle(.clickable(.borderless))
        }
        .scaledFont(size: 13)
        .fixedSize(horizontal: false, vertical: true)
        .cardSurface()
        .accessibilityElement(children: .contain)
        #if os(iOS) && DEBUG && targetEnvironment(simulator)
            .onChange(of: chat.draft, initial: true) { _, text in
                guard ProcessInfo.processInfo.environment["USUALBOT_DEMO"] == "RoutineReply",
                    !text.isEmpty, item.failure == nil, chat.phase == .ready
                else { return }
                let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ReplyReady")
                try? Data(String(ProcessInfo.processInfo.processIdentifier).utf8).write(to: file, options: .atomic)
            }
        #endif
    }

    @ViewBuilder private var actions: some View {
        if item.failure == nil, isOnline {
            Button {
                Task { await chat.check() }
            } label: {
                actionTitle("Check Again")
            }
            .disabled(!chat.canReply)
        }
        Button {
            chat.putBack(item.id)
        } label: {
            actionTitle("Put Back in Message")
        }
        .disabled(!chat.canWrite)
        Button {
            chat.dismiss(item.id)
        } label: {
            actionTitle("Dismiss").foregroundStyle(Theme.secondaryInk)
        }
    }

    @ViewBuilder private func actionTitle(_ title: LocalizedStringKey) -> some View {
        #if os(iOS)
            Text(title).frame(minHeight: 44).contentShape(Rectangle())
        #else
            Text(title)
        #endif
    }
}

/// The Inbox's unread count on the Routines buttons; nothing when all is read.
struct InboxBadge: View {
    let count: Int
    /// In a row or the sidebar's capsule, not over a button's corner.
    var inline = false

    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .scaledFont(size: 10, weight: .semibold)
                .monospacedDigit()
                .foregroundStyle(Theme.newPillInk)
                .padding(.horizontal, 4)
                .zoomedFrame(minWidth: 15, minHeight: 15)
                .background(Theme.newPill, in: Capsule())
                .offset(x: inline ? 0 : 4, y: inline ? 0 : -4)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// The Inbox's unread count over a Routines button, and said with it.
    func inboxBadge(_ count: Int) -> some View {
        overlay(alignment: .topTrailing) { InboxBadge(count: count) }
            .accessibilityValue(count > 0 ? Text("\(count) unread in the Inbox") : Text(verbatim: ""))
    }
}
