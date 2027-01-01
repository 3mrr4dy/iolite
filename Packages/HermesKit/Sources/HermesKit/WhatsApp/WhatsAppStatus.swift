import Foundation

/// What the `whatsapp-desk` plugin says about the WhatsApp Bot's private replies: counts and times,
/// never a message, name or number. Read strictly, as on the web: an answer that isn't the one
/// agreed on is unreadable, never a made-up 0.
public struct WhatsAppStatus: Equatable, Sendable {
    /// How the reply worker answered its own ping. It says nothing about WhatsApp being online.
    public enum Worker: String, Sendable {
        case ready, unreachable, unexpected
        case notConfigured = "not_configured"
    }

    /// Replies whose state changed in the last 24 hours, each counted once.
    public struct Outcomes: Equatable, Sendable {
        public let processing, queued, sent, failed, unknown: Int
        public let lastChange: Date?
    }

    /// What's in the queue at this moment, each counted once in `waiting`, `running`, `retryWait`
    /// or `leaseExpired`.
    public struct Queue: Equatable, Sendable {
        public let total, waiting, running, retryWait, leaseExpired: Int
        /// How many of those had begun sending. Already counted above, so never added to them.
        public let fenced: Int
        public let oldestReceived: Date?
    }

    /// The plugin's own "no", which it may send with a 200 or an error status.
    enum Refusal: String {
        case busy, unavailable
        case profileOnly = "profile_only"
    }

    public let checkedAt: Date
    public let worker: Worker
    public let hasAssistant: Bool
    public let hasOwnerBridge: Bool
    /// `nil` when the plugin couldn't read it, which isn't the same as nothing there.
    public let outcomes: Outcomes?
    public let queue: Queue?
}

extension WhatsAppStatus {
    enum Answer: Equatable {
        case status(WhatsAppStatus)
        case refused(Refusal)
        case unreadable
    }

    static func read(_ data: Data) -> Answer {
        struct Verdict: Decodable {
            let ok: Bool
            let error: String?
        }
        let decoder = JSONDecoder()
        if let verdict = try? decoder.decode(Verdict.self, from: data), !verdict.ok {
            return .refused(verdict.error.flatMap(Refusal.init) ?? .unavailable)
        }
        guard let status = try? decoder.decode(WhatsAppStatus.self, from: data) else { return .unreadable }
        return .status(status)
    }
}

extension WhatsAppStatus: Decodable {
    private enum Keys: String, CodingKey {
        case ok, version, configured, bridge, outcomes, queue
        case checkedAt = "checked_at"
        case windowHours = "window_hours"
    }

    private enum ConfiguredKeys: String, CodingKey {
        case assistant
        case ownerBridge = "owner_bridge"
    }

    public init(from decoder: any Decoder) throws {
        let answer = try decoder.container(keyedBy: Keys.self)
        guard try answer.decode(Bool.self, forKey: .ok), try answer.decode(Int.self, forKey: .version) == 1,
            try answer.decode(Int.self, forKey: .windowHours) == 24,
            let worker = Worker(rawValue: try answer.decode(String.self, forKey: .bridge))
        else { throw Unreadable() }
        self.worker = worker
        checkedAt = try answer.time(.checkedAt)
        let configured = try answer.nestedContainer(keyedBy: ConfiguredKeys.self, forKey: .configured)
        hasAssistant = try configured.decode(Bool.self, forKey: .assistant)
        hasOwnerBridge = try configured.decode(Bool.self, forKey: .ownerBridge)
        // Null is "couldn't read it"; a part left out altogether isn't the agreed answer.
        outcomes = try answer.decode(Outcomes?.self, forKey: .outcomes)
        queue = try answer.decode(Queue?.self, forKey: .queue)
    }
}

extension WhatsAppStatus.Outcomes: Decodable {
    private enum Keys: String, CodingKey {
        case total, processing, queued, sent, failed, unknown
        case lastChange = "last_change_at"
    }

    public init(from decoder: any Decoder) throws {
        let row = try decoder.container(keyedBy: Keys.self)
        processing = try row.count(.processing)
        queued = try row.count(.queued)
        sent = try row.count(.sent)
        failed = try row.count(.failed)
        unknown = try row.count(.unknown)
        lastChange = try row.timeOrNone(.lastChange)
        guard try row.count(.total) == processing + queued + sent + failed + unknown else { throw Unreadable() }
    }
}

extension WhatsAppStatus.Queue: Decodable {
    private enum Keys: String, CodingKey {
        case total, waiting, running, fenced
        case retryWait = "retry_wait"
        case leaseExpired = "lease_expired"
        case oldestReceived = "oldest_received_at"
    }

    public init(from decoder: any Decoder) throws {
        let row = try decoder.container(keyedBy: Keys.self)
        total = try row.count(.total)
        waiting = try row.count(.waiting)
        running = try row.count(.running)
        retryWait = try row.count(.retryWait)
        leaseExpired = try row.count(.leaseExpired)
        fenced = try row.count(.fenced)
        oldestReceived = try row.timeOrNone(.oldestReceived)
        guard total == waiting + running + retryWait + leaseExpired, fenced <= total else { throw Unreadable() }
    }
}

private struct Unreadable: Error {}

extension KeyedDecodingContainer {
    /// Up to the plugin's own limit, so a sum of them can't overflow.
    fileprivate func count(_ key: Key) throws -> Int {
        let count = try decode(Int.self, forKey: key)
        guard (0...1_000_000_000).contains(count) else { throw Unreadable() }
        return count
    }

    /// `2026-12-31T10:00:00Z`, the one form the plugin writes.
    fileprivate func time(_ key: Key) throws -> Date {
        let text = try decode(String.self, forKey: key)
        guard text.utf8.count == 20, let date = try? Date(text, strategy: .iso8601) else { throw Unreadable() }
        return date
    }

    fileprivate func timeOrNone(_ key: Key) throws -> Date? {
        guard contains(key) else { throw Unreadable() }
        return try decodeNil(forKey: key) ? nil : time(key)
    }
}
