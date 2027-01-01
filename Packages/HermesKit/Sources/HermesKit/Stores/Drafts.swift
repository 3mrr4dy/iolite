import Foundation
import Observation
import os

/// A quote waiting with a draft: a message you're replying to, above the message box with what you
/// said to it, or words you picked from one, among your own. The message box's `QuotedMessage`, as a draft keeps it.
public struct DraftQuote: Codable, Hashable, Sendable {
    public var author: String
    public var excerpt: String
    public var mention: String?
    public var lines: [String]
    public var note: String
    /// Where it goes in the draft's text, in UTF-16; `nil` waits above the box, as does every quote
    /// kept by an earlier version.
    public var at: Int?
    /// Tells it from another quote that shows the same few words.
    public var twin: Int?

    public init(
        author: String, excerpt: String, mention: String?, lines: [String], note: String, at: Int? = nil,
        twin: Int? = nil
    ) {
        self.author = author
        self.excerpt = excerpt
        self.mention = mention
        self.lines = lines
        self.note = note
        self.at = at
        self.twin = twin
    }
}

/// What you've typed and not sent, the quotes you're replying to and the messages you pinned, for
/// each chat and room, and the messages each chat holds to send once it's connected
/// (`ChatThread+Outbox.swift`). It never goes to the gateway, so your other devices don't have it.
/// On disk it lives in Application Support, because the system may empty Caches; it's left out of
/// backups, and deleted on sign-out.
@MainActor
public final class Drafts {
    /// One chat's draft, watched on its own: typing in one chat used to redraw the message box of
    /// every chat kept built, since they all read one dictionary.
    @MainActor @Observable final class Entry {
        var text = ""
        var quotes: [DraftQuote] = []
        var pins: [PinnedMessage] = []
        /// How often `text` changed, back to the same words included. Not watched.
        @ObservationIgnored var edits = 0
    }

    /// Made on first read, so a message box watches its entry before anything is typed in it.
    private var entries: [Contact.ID: Entry] = [:]
    /// Messages waiting to send, by chat. Not watched: the chat shows its own copy.
    private var outboxes: [Contact.ID: [QueuedMessage]] = [:]
    /// Routine replies belong to a particular run, never to the Bot's ordinary chat.
    private var replies: [InboxResult.ID: InboxWords] = [:]

    struct InboxWords: Codable, Equatable {
        var text = ""
        var undelivered: [UndeliveredReply] = []
        var putBack: UndeliveredReply?
    }

    func words(for result: InboxResult.ID) -> InboxWords { replies[result] ?? InboxWords() }

    @discardableResult
    func keep(_ words: InboxWords, for result: InboxResult.ID, flush: Bool = false) -> Bool {
        let next = words.text.nonBlank == nil && words.undelivered.isEmpty ? nil : words
        if replies[result] != next || flush {
            replies[result] = next
            saveSoon()
        }
        return !flush || saveChanges()
    }

    /// The gateway reuses profile names. Never leave a previous Bot's words
    /// under a name another Bot can take.
    func retireReplies(for profile: String, movingTo successor: String?) {
        let prefix = profile + "/"
        let old = replies.filter { $0.key.hasPrefix(prefix) }
        guard !old.isEmpty else { return }
        for (id, words) in old {
            replies[id] = nil
            guard let successor else { continue }
            let key = successor + "/" + id.dropFirst(prefix.count)
            if replies[key] == nil { replies[key] = words }
        }
        saveSoon()
        save()
    }

    /// `nil` keeps drafts only while the app runs, as the demo does.
    private let directory: URL?
    private var gateway: GatewayAddress?
    /// A change waiting to be written.
    private var pendingSave: Task<Void, Never>?
    /// The file is there but couldn't be read, as when iOS starts the app before the phone was
    /// first unlocked: it isn't saved over, as it may hold the only copy of a message waiting to
    /// send, and it's read again at the next save.
    private var unreadable = false
    /// Set by the app: what couldn't be read at first was read now, waiting messages included.
    var recovered: (() -> Void)?
    /// The sign-in these were written under ended, perhaps in the middle of sending one. Set before
    /// `load`: in each chat the first message that waits is "Not sent" until you retry it, and the
    /// ones behind it wait for that.
    var holdsOutbox = false
    /// A verified server move found work it couldn't safely put in this account's file.
    public internal(set) var leftOnPreviousServer = false
    /// Set by the app: what was held is saved that way.
    var outboxHeld: (() -> Void)?

    private static let log = Logger(subsystem: "UsualBot", category: "drafts")

    nonisolated static var deviceDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "UsualBot/Drafts", directoryHint: .isDirectory)
    }

    init(directory: URL? = nil) {
        self.directory = directory
    }

    /// The session list checks unopened chats too. Looking one up mustn't make a draft entry.
    func hasUnsentWork(in id: Contact.ID) -> Bool {
        if outboxes[id]?.isEmpty == false { return true }
        guard let draft = entries[id] else { return false }
        return !draft.quotes.isEmpty || draft.text.nonBlank != nil
    }

    /// The text in `id`'s message box; empty when there is none.
    public subscript(id: Contact.ID) -> String {
        get { entry(id).text }
        set {
            guard newValue != self[id] else { return }
            entry(id).text = newValue
            entry(id).edits += 1
            saveSoon()
        }
    }

    /// How often the text in `id`'s message box changed, without watching it: a chat opening at
    /// its NEW line asks whether you typed since, even if you then deleted it.
    public func edits(of id: Contact.ID) -> Int { entry(id).edits }

    /// The quotes waiting above `id`'s message box, oldest first.
    public subscript(quotes id: Contact.ID) -> [DraftQuote] {
        get { entry(id).quotes }
        set {
            guard newValue != self[quotes: id] else { return }
            entry(id).quotes = newValue
            saveSoon()
        }
    }

    /// The messages `id` holds to send, oldest first. Written at once, not half a second later: a
    /// message that's been sent is gone from the box, so this is its only copy.
    subscript(outbox id: Contact.ID) -> [QueuedMessage] {
        get { outboxes[id] ?? [] }
        set {
            guard newValue != self[outbox: id] else { return }
            outboxes[id] = newValue.isEmpty ? nil : newValue
            saveSoon()
            save()
        }
    }

    /// The chats that hold messages to send.
    var waiting: [Contact.ID] { Array(outboxes.keys) }

    /// The messages pinned in `id`, in the order you pinned them.
    public subscript(pins id: Contact.ID) -> [PinnedMessage] {
        get { entry(id).pins }
        set {
            guard newValue != self[pins: id] else { return }
            entry(id).pins = newValue
            saveSoon()
        }
    }

    private func entry(_ id: Contact.ID) -> Entry {
        if let entry = entries[id] { return entry }
        let entry = Entry()
        entries[id] = entry
        return entry
    }

    /// Puts these drafts in place of all the others, telling only the message boxes whose draft changed.
    private func show(
        texts: [Contact.ID: String], quotes: [Contact.ID: [DraftQuote]], outboxes: [Contact.ID: [QueuedMessage]] = [:],
        pins: [Contact.ID: [PinnedMessage]] = [:], replies: [InboxResult.ID: InboxWords] = [:]
    ) {
        self.outboxes = outboxes
        self.replies = replies
        for id in Set(entries.keys).union(texts.keys).union(quotes.keys).union(pins.keys) {
            let entry = entry(id)
            entry.text = texts[id] ?? ""
            entry.quotes = quotes[id] ?? []
            entry.pins = pins[id] ?? []
        }
    }

    /// The file: a chat's quotes beside its text. Files written before quotes were kept hold the
    /// texts alone, as a plain dictionary.
    private struct Stored: Codable {
        var texts: [Contact.ID: String]
        var quotes: [Contact.ID: [DraftQuote]]
        /// Optional, so files from before the outbox still load.
        var outbox: [Contact.ID: [QueuedMessage]]?
        /// Missing from files written before pins were kept.
        var pins: [Contact.ID: [PinnedMessage]]?
        var replies: [InboxResult.ID: InboxWords]?

        static func read(_ data: Data) throws -> Self {
            let decoder = JSONDecoder()
            if let current = try? decoder.decode(Self.self, from: data) { return current }
            let legacy = try decoder.decode([Contact.ID: String].self, from: data)
            return Self(texts: legacy, quotes: [:])
        }
    }

    /// Whether the file still has the chats earlier versions kept from New Chat, which is gone. Only
    /// the key is looked at, so what it holds can't fail a launch; the next save leaves it out.
    private struct LeftOver: Decodable {
        let hasEarlierChats: Bool

        private enum CodingKeys: String, CodingKey { case earlier }

        init(from decoder: Decoder) throws {
            hasEarlierChats = (try? decoder.container(keyedBy: CodingKeys.self).contains(.earlier)) ?? false
        }
    }

    /// Writes a change that's still waiting, before the app goes away.
    public func save() {
        _ = saveChanges()
    }

    private func saveChanges() -> Bool {
        guard pendingSave != nil else { return true }
        pendingSave?.cancel()
        pendingSave = nil
        guard let url = fileURL, var directory else { return directory == nil }
        let held = holdsOutbox
        guard !unreadable || recover(from: url) else {
            Self.log.error("Drafts aren't readable yet, so they weren't saved")
            return false
        }
        // Spaces and line breaks alone aren't a draft worth keeping.
        let kept = Stored(
            texts: entries.compactMapValues { $0.text.nonBlank != nil ? $0.text : nil },
            quotes: entries.compactMapValues { $0.quotes.isEmpty ? nil : $0.quotes },
            outbox: outboxes.isEmpty ? nil : outboxes,
            pins: entries.compactMapValues { $0.pins.isEmpty ? nil : $0.pins },
            replies: replies.isEmpty ? nil : replies)
        do {
            guard
                !kept.texts.isEmpty || !kept.quotes.isEmpty || kept.outbox != nil || kept.pins?.isEmpty == false
                    || kept.replies != nil
            else {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                if held { finishHolding() }
                return true
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // On the folder: an atomic write replaces the file, and with it anything set on the file.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? directory.setResourceValues(values)
            // Readable once the phone has been unlocked since it started, so a background launch
            // doesn't find it empty.
            try JSONEncoder().encode(kept).write(
                to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            if held { finishHolding() }
            return true
        } catch {
            Self.log.error("Couldn't save drafts: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Reads what this device keeps for `gateway`.
    func load(for gateway: GatewayAddress) {
        self.gateway = gateway
        guard let url = fileURL else { return }
        let data = try? Data(contentsOf: url)
        let stored = data.flatMap { try? Stored.read($0) }
        // A partial file must never turn into an empty save during sign-in recovery.
        unreadable = stored == nil && (data != nil || FileManager.default.fileExists(atPath: url.path))
        if let data, let stored {
            show(
                texts: stored.texts, quotes: stored.quotes, outboxes: takingBack(stored.outbox),
                pins: stored.pins ?? [:], replies: stored.replies ?? [:])
            if (try? JSONDecoder().decode(LeftOver.self, from: data))?.hasEarlierChats == true { saveSoon() }
        } else {
            show(texts: [:], quotes: [:])
        }
        // Before anything can go.
        if holdsOutbox, !unreadable {
            saveSoon()
            save()
        }
    }

    private func takingBack(_ saved: [Contact.ID: [QueuedMessage]]?) -> [Contact.ID: [QueuedMessage]] {
        guard holdsOutbox else { return saved ?? [:] }
        return Self.held(saved ?? [:])
    }

    private static func held(_ saved: [Contact.ID: [QueuedMessage]]) -> [Contact.ID: [QueuedMessage]] {
        saved.mapValues { messages in
            messages.enumerated().map { index, message in
                guard index == 0 || message.outbox == .sending, message.outbox != .failed else { return message }
                var message = message
                message.outbox = .failed
                message.failure = String(
                    localized: "Your sign-in ended before this was confirmed. Check the chat, then send it again.")
                return message
            }
        }
    }

    /// Make the hold durable before changing the file's name. A crash between
    /// the move and the next sign-in must not allow an uncertain send to run.
    static func moveHeldFile(from source: URL, to destination: URL) throws {
        let files = FileManager.default
        guard files.fileExists(atPath: source.path) else { return }
        guard !files.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
        var stored = try Stored.read(Data(contentsOf: source))
        var folder = destination.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        if let queue = stored.outbox, !queue.isEmpty {
            stored.outbox = held(queue)
            try JSONEncoder().encode(stored).write(
                to: source, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        try files.moveItem(at: source, to: destination)
    }

    private func finishHolding() {
        holdsOutbox = false
        outboxHeld?()
    }

    /// Reads the file again if it couldn't be read at load.
    func readAgainIfUnreadable() {
        guard unreadable, let url = fileURL else { return }
        _ = recover(from: url)
    }

    /// Reads the file that couldn't be read at load, keeping what changed since where both have
    /// something. `false` while it still can't be read.
    private func recover(from url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), let stored = try? Stored.read(data) else { return false }
        unreadable = false
        for (id, text) in stored.texts where entry(id).text.isEmpty { entry(id).text = text }
        for (id, quotes) in stored.quotes where entry(id).quotes.isEmpty { entry(id).quotes = quotes }
        for (id, pins) in stored.pins ?? [:] where entry(id).pins.isEmpty { entry(id).pins = pins }
        for (id, waiting) in takingBack(stored.outbox) where outboxes[id] == nil { outboxes[id] = waiting }
        replies.merge(stored.replies ?? [:]) { current, _ in current }
        if holdsOutbox || (try? JSONDecoder().decode(LeftOver.self, from: data))?.hasEarlierChats == true { saveSoon() }
        recovered?()
        return true
    }

    /// Forgets everything on signing out.
    func clear() {
        pendingSave?.cancel()
        pendingSave = nil
        unreadable = false
        holdsOutbox = false
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        show(texts: [:], quotes: [:])
        gateway = nil
    }

    /// Lets go of this gateway's without saving.
    func abandon() {
        pendingSave?.cancel()
        pendingSave = nil
        gateway = nil
    }

    /// Lets go of this gateway's, saved for coming back to it.
    func unload() {
        save()
        unreadable = false
        show(texts: [:], quotes: [:])
        gateway = nil
    }

    /// A Bot renamed on the gateway keeps its draft and pins.
    func move(from old: Contact.ID, to new: Contact.ID) {
        if let waiting = outboxes.removeValue(forKey: old) {
            outboxes[new, default: []] += waiting
            saveSoon()
        }
        guard let from = entries[old], !from.text.isEmpty || !from.quotes.isEmpty || !from.pins.isEmpty else { return }
        let to = entry(new)
        if to.text.isEmpty { to.text = from.text }
        if to.quotes.isEmpty { to.quotes = from.quotes }
        if to.pins.isEmpty { to.pins = from.pins }
        from.text = ""
        from.quotes = []
        from.pins = []
        saveSoon()
    }

    /// Drops the draft and pins of a Bot or room that's gone.
    func forget(_ id: Contact.ID) {
        if outboxes.removeValue(forKey: id) != nil { saveSoon() }
        guard let entry = entries[id], !entry.text.isEmpty || !entry.quotes.isEmpty || !entry.pins.isEmpty
        else { return }
        entry.text = ""
        entry.quotes = []
        entry.pins = []
        saveSoon()
    }

    /// Typing writes at most twice a second, so a quit that isn't a clean one loses half a
    /// second at most.
    private func saveSoon() {
        guard pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private var fileURL: URL? {
        guard let directory, let gateway else { return nil }
        return directory.appending(path: gateway.fileName)
    }
}
