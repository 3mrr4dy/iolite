import Foundation
import Observation

/// A reply that isn't in the run as far as this device knows.
public struct UndeliveredReply: Identifiable, Equatable, Sendable, Codable {
    /// Its submission ID, which the gateway's own copy carries.
    public let id: String
    public let text: String
    /// Why it didn't go; `nil` when the gateway never answered, so it may have it.
    public let failure: String?
}

/// One Inbox result, open to read and to reply to. Reading doesn't attach: the run's messages come
/// from its stored session. The first reply attaches to that session and carries the run on as a
/// chat, as Hermes's own apps do: Hermes turns a finished run into an ordinary chat on its first
/// message. The reply streams here; the Bot's own chat isn't touched.
///
/// Your words stay with the run until the gateway has them. A reply it turned down goes back in
/// the field. One it never answered for may have arrived, so it's never sent again by itself: the
/// run is read again and its submission ID looked for. Its text alone never settles it.
@MainActor
@Observable
public final class InboxChat: Identifiable {
    public enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    public let result: InboxResult
    nonisolated public var id: InboxResult.ID { result.id }
    public private(set) var state = ThreadState()
    public private(set) var phase: Phase = .loading
    /// Why the last reply didn't go, until the next one.
    public private(set) var problem: String?
    /// Why the run couldn't be read again after the link dropped, until it is.
    public private(set) var reloadProblem: String?
    /// What you're writing.
    public var draft = "" {
        didSet {
            if let back = putBackReply, !isSending, let words = draft.nonBlank,
                words.trimmingCharacters(in: .whitespacesAndNewlines) != back.text
            {
                putBackReply = nil
            }
            keep()
        }
    }
    public private(set) var undelivered: [UndeliveredReply] = [] { didSet { keep() } }
    /// Attaching or sending a reply.
    public private(set) var isSending = false
    /// Attaching again, to catch up with the run. Sends nothing.
    public private(set) var isCatchingUp = false

    /// The live session once a reply attached to it.
    @ObservationIgnored private(set) var sessionID: String?
    /// The connection that session was attached on: another one doesn't carry its events.
    @ObservationIgnored private weak var attachedOn: AnyObject?
    /// What's shown may be behind the gateway, until the run is read again.
    @ObservationIgnored private var isBehind = false
    /// What showed when the link dropped, with the reply still streaming.
    @ObservationIgnored private var beforeDrop: ThreadState?
    /// The last reply the gateway took, until a copy of the run has it.
    @ObservationIgnored private var lastReply: (id: String, text: String)?
    /// Events that come while attaching, before the session's ID is known here.
    @ObservationIgnored private var held: [GatewayEvent]?
    /// A reply put back in the field: sent again unchanged it keeps its ID, and the gateway answers
    /// for the first one rather than taking it twice.
    @ObservationIgnored private var putBackReply: UndeliveredReply? { didSet { keep() } }
    @ObservationIgnored private weak var storage: Drafts?
    @ObservationIgnored private var pending: UndeliveredReply?
    /// Changes whenever the transcript is replaced or added to, so a slower read is dropped.
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var isAbandoned = false
    @ObservationIgnored private let backend: any InboxBackend

    init(result: InboxResult, backend: any InboxBackend, storage: Drafts? = nil) {
        self.result = result
        self.backend = backend
        if let words = storage?.words(for: result.id) {
            draft = words.text
            undelivered = words.undelivered
            putBackReply = words.putBack
        }
        self.storage = storage
    }

    /// Before submission a relaunch should offer the draft. Afterwards it must
    /// ask the gateway about the original ID before offering to send anything.
    @discardableResult private func keep(flush: Bool = false) -> Bool {
        guard !isAbandoned, let storage else { return true }
        var words = Drafts.InboxWords(text: draft, undelivered: undelivered, putBack: putBackReply)
        if let pending, !words.undelivered.contains(where: { $0.id == pending.id }) {
            if pending.failure != nil && words.text.nonBlank == nil {
                words.text = pending.text
            } else {
                words.undelivered.append(pending)
            }
        }
        return storage.keep(words, for: id, flush: flush)
    }

    /// Whether you can write: the run has ended, and nothing is running in it now.
    public var canWrite: Bool { !result.running && phase == .ready && !state.isRunning && !isSending }
    /// Whether a reply can go: also not while the run is being read again.
    public var canReply: Bool { canWrite && !isCatchingUp }

    /// It holds words the gateway may not have, so closing it mustn't lose them.
    var keepsWords: Bool {
        isSending || isCatchingUp || draft.nonBlank != nil || !undelivered.isEmpty
    }

    private var awaitsReceipt: Bool {
        putBackReply != nil || undelivered.contains { $0.failure == nil }
    }

    /// Reads the run's messages. While a reply is attached, its live state wins.
    public func load() async {
        guard sessionID == nil, !isSending, !isCatchingUp, !isAbandoned else { return }
        let started = revision
        do {
            let stored = try await backend.storedRun(of: result)
            guard !isAbandoned else { return }
            arrived(stored.submissionIDs)
            guard revision == started else { return }
            let loaded = ThreadState(history: stored.history, running: result.running)
            if !isMissingWords(loaded, ids: stored.submissionIDs) { show(loaded) }
            phase = .ready
        } catch {
            if phase != .ready, !isAbandoned { phase = .failed(RoutineList.describe(error)) }
        }
        if phase == .ready { await catchUp() }
    }

    // MARK: - Replying

    /// Sends what you wrote.
    public func send() async {
        guard canReply, !isAbandoned, draft.nonBlank != nil else { return }
        let text = draft
        draft = ""
        await reply(text)
    }

    /// Replies in the run's session, attaching to it first.
    public func reply(_ written: String) async {
        let text = written.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canReply, !isAbandoned, !text.isEmpty else { return }
        let again = putBackReply?.text == text ? putBackReply : nil
        let id = again?.id ?? UUID().uuidString
        var bubble: Int?
        isSending = true
        pending = UndeliveredReply(id: id, text: written, failure: String(localized: "Not sent"))
        keep()
        problem = nil
        revision += 1
        do {
            forgetOldLink()
            if sessionID == nil {
                let opened = try await attach()
                guard !isAbandoned else { return finishSending() }
                // A receipt can arrive between Put Back and the final attach.
                if again != nil, opened.submissionIDs.contains(id) { return finishSending() }
                guard !opened.running else {
                    giveBack(id, text, String(localized: "It's still running. Reply when it's done."))
                    return finishSending()
                }
            }
            guard let sessionID else { throw GatewayError.disconnected }
            putBackReply = nil
            pending = UndeliveredReply(id: id, text: text, failure: nil)
            guard keep(flush: true) else {
                giveBack(id, written, String(localized: "Not sent. Check the storage on this device and try again."))
                putBackReply = again
                return finishSending()
            }
            state.sendLocally(text)
            bubble = state.items.last?.id
            let answer = try await backend.submit(text, sessionID: sessionID, submissionID: id)
            guard !isAbandoned else { return finishSending() }
            lastReply = (id, text)
            // The gateway may answer for the first one, whose turn is over and sends nothing more.
            if again != nil { isBehind = true }
            if let answer {
                // The demo's answer; a gateway's arrives as events.
                state.apply(
                    GatewayEvent(
                        type: "message.complete", sessionID: sessionID, seq: nil, payload: ["text": .string(answer)]))
            }
        } catch {
            guard !isAbandoned else { return finishSending() }
            if let bubble {
                state.moveSendToOutbox(bubble)
                state.endTurnLocally()
            }
            if bubble == nil || Self.isRefusal(error) {
                giveBack(id, text, String(localized: "Couldn't send: \(AppModel.describe(error))"))
            } else {
                undelivered.append(UndeliveredReply(id: id, text: text, failure: nil))
                isBehind = true
            }
        }
        finishSending()
        await catchUp()
    }

    private func finishSending() {
        pending = nil
        keep(flush: true)
        isSending = false
        if isClosed { release() }
    }

    /// The gateway said no, so it doesn't have the reply. Its internal error says neither.
    private static func isRefusal(_ error: any Error) -> Bool {
        if case GatewayError.rpc(let code, _) = error { return code != -32603 }
        return false
    }

    /// In the field again, or beside what you've written since.
    private func giveBack(_ id: String, _ text: String, _ why: String) {
        if draft.nonBlank == nil {
            draft = text
            problem = why
        } else {
            undelivered.append(UndeliveredReply(id: id, text: text, failure: why))
        }
    }

    // MARK: - Replies the gateway may not have

    /// Puts it before what you're writing, for you to send.
    public func putBack(_ id: UndeliveredReply.ID) {
        guard let item = undelivered.first(where: { $0.id == id }) else { return }
        if let written = draft.nonBlank {
            draft = "\(item.text)\n\n\(written)"
        } else {
            draft = item.text
            putBackReply = item.failure == nil ? item : nil
        }
        dismiss(id)
    }

    public func dismiss(_ id: UndeliveredReply.ID) {
        undelivered.removeAll { $0.id == id }
    }

    /// Reads the run again to look for them. Sends nothing.
    public func check() async {
        isBehind = true
        await catchUp()
    }

    /// The gateway has these.
    private func arrived(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        if undelivered.contains(where: { ids.contains($0.id) }) { undelivered.removeAll { ids.contains($0.id) } }
        if let back = putBackReply, ids.contains(back.id) {
            // Put back while in doubt, and it had gone: sending it now would ask twice.
            if draft.trimmingCharacters(in: .whitespacesAndNewlines) == back.text { draft = "" }
            putBackReply = nil
        }
    }

    // MARK: - The live session

    /// Reads the run again when the link dropped under a reply, and follows one still coming.
    /// Called when the link is back. Sends nothing, and does nothing when nothing was missed.
    public func catchUp() async {
        guard !isSending, !isCatchingUp, !isClosed, !isAbandoned else { return }
        forgetOldLink()
        guard phase == .ready else {
            // It couldn't be read while the link was down.
            if case .failed = phase { await load() }
            return
        }
        guard isBehind else { return }
        isCatchingUp = true
        do {
            _ = try await attach()
            // The attach leaves out the older rows of a long run, and the stored copy has them all.
            if awaitsReceipt, !isAbandoned, let stored = try? await backend.storedRun(of: result) {
                arrived(stored.submissionIDs)
            }
            reloadProblem = nil
        } catch {
            // Cut off again, it's read once more when the link is back.
            if error as? GatewayError != .disconnected, !isAbandoned {
                reloadProblem = String(localized: "Couldn't load this run again: \(AppModel.describe(error))")
            }
        }
        isCatchingUp = false
        if isClosed { release() }
    }

    /// Attaches to the run's session and takes its transcript, then what happened since.
    private func attach() async throws -> BotChat.Opened {
        sessionID = nil
        held = []
        defer { held = nil }
        let link = backend.connection
        var opened = try await backend.attach(result)
        // Without the snapshot's place in the events there's no telling which of these it has. A turn
        // that ended meanwhile would seem to run for good, so that one is read once more.
        if opened.lastSequence == nil, opened.running,
            held?.contains(where: { $0.type == "message.complete" && $0.sessionID == opened.sessionID }) == true
        {
            held = []
            opened = try await backend.attach(result)
        }
        guard !isAbandoned else { return opened }
        // A session attached on a link that has gone since isn't attached any more.
        guard link === backend.connection else { throw GatewayError.disconnected }
        sessionID = opened.sessionID
        attachedOn = link
        adopt(opened)
        if let since = opened.lastSequence {
            state.beginReplay(missed: false)
            for event in held ?? [] where event.sessionID == opened.sessionID && (event.seq ?? 0) > since {
                apply(event)
            }
            state.endReplay()
        }
        return opened
    }

    /// Takes the gateway's copy of the run, unless what shows has words it lacks.
    private func adopt(_ opened: BotChat.Opened) {
        let ids = opened.submissionIDs
        arrived(ids)
        isBehind = false
        var loaded = ThreadState(history: opened.history, running: opened.running, inflight: opened.inflight)
        if opened.running {
            // A turn that just started may not be stored yet, and its prompt is yours.
            if let lastReply, opened.inflight == nil, !holds(lastReply, in: loaded, ids: ids) {
                loaded.sendLocally(lastReply.text)
            }
            loaded.keepReplySoFar(from: beforeDrop ?? state)
        } else if isMissingWords(loaded, ids: ids) || opened.history.isEmpty && opened.historyOmitted {
            isBehind = true
            return
        }
        show(loaded)
    }

    private func show(_ loaded: ThreadState) {
        revision += 1
        state = loaded
        beforeDrop = nil
        if !loaded.isRunning { lastReply = nil }
    }

    /// Whether `loaded` lacks the last reply the gateway took, or has less of its answer than shows.
    private func isMissingWords(_ loaded: ThreadState, ids: Set<String>) -> Bool {
        guard let lastReply else { return false }
        guard holds(lastReply, in: loaded, ids: ids) else { return true }
        let shown = Self.answer(in: state)
        let stored = Self.answer(in: loaded)
        return shown.count > stored.count && shown.hasPrefix(stored)
    }

    /// Only for what shows, never for whether a reply arrived: the legacy dialect keeps no IDs, so
    /// there a reply the gateway took is known by its words.
    private func holds(_ reply: (id: String, text: String), in loaded: ThreadState, ids: Set<String>) -> Bool {
        if ids.contains(reply.id) { return true }
        let count = { (state: ThreadState) in state.items.count { $0.content == .user(reply.text) } }
        return count(loaded) >= max(count(state), 1)
    }

    /// The Bot's words since your last message.
    private static func answer(in state: ThreadState) -> String {
        let prompt = state.items.lastIndex { if case .user = $0.content { true } else { false } }
        return state.items[(prompt.map { $0 + 1 } ?? 0)...].compactMap {
            if case .assistant(let text) = $0.content { text.nonBlank } else { nil }
        }
        .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keeps an event that came while attaching.
    func hold(_ event: GatewayEvent) {
        guard held != nil else { return }
        held?.append(event)
        if held!.count > 256 { held?.removeFirst() }
    }

    func apply(_ event: GatewayEvent) {
        revision += 1
        if let id = event.payload["submission_id"]?.stringValue { arrived([id]) }
        state.apply(event)
    }

    /// The socket dropped. A reply under way is shown as stopped until the link is back
    /// (`catchUp`); with none, the next reply attaches again.
    func detached() {
        guard sessionID != nil else { return }
        sessionID = nil
        revision += 1
        if awaitsReceipt { isBehind = true }
        guard state.isRunning else { return }
        beforeDrop = state
        state.endTurnLocally()
        isBehind = true
    }

    /// A new link can take over before the old one is seen to drop.
    private func forgetOldLink() {
        if sessionID != nil, attachedOn !== backend.connection { detached() }
    }

    /// Lets go of its session. A reply on its way still goes, and what comes of it is kept.
    func close() {
        keep(flush: true)
        isClosed = true
        if !isSending, !isCatchingUp { release() }
    }

    func reopen() {
        isClosed = false
        if awaitsReceipt { isBehind = true }
    }

    /// Signed out, or another gateway: nothing more goes from here, nor to the next one.
    func abandon() {
        isClosed = true
        isAbandoned = true
        sessionID = nil
        if state.isRunning { state.endTurnLocally() }
    }

    private func release() {
        guard let sessionID else { return }
        self.sessionID = nil
        if state.isRunning {
            beforeDrop = state
            state.endTurnLocally()
            isBehind = true
        }
        let backend = backend
        Task { await backend.detach(sessionID: sessionID) }
    }
}

extension BotChat.Opened {
    /// Messages this copy of the chat holds, by the ID they were sent under: stored ones, and those
    /// waiting or running.
    fileprivate var submissionIDs: Set<String> {
        var ids = Set(history.compactMap(\.submissionID))
        for row in CanonicalProtocol.rows(queue?["pending"]) {
            if let id = row["input_id"]?.stringValue { ids.insert(id) }
        }
        return ids
    }
}
