import Foundation
import Observation

/// The WhatsApp Bot's status, only for the Bot whose profile is `whatsapp` and only where the
/// gateway's `whatsapp-desk` plugin is on. It only reads.
///
/// Whether it's there comes from Hermes's own list of plugins, which costs the plugin nothing. The
/// status is read when it's opened and on Refresh, never on a timer: the plugin answers only a few
/// reads a minute, for every device together.
@MainActor
@Observable
public final class WhatsAppDesk {
    public struct Reading: Equatable, Sendable {
        public let status: WhatsAppStatus
        /// When it came, by this device's clock.
        public let at: Date

        /// Old enough to say so: nothing here refreshes by itself.
        public func isOld(at now: Date) -> Bool { now.timeIntervalSince(at) >= 300 }
    }

    nonisolated static let profile = "whatsapp"
    nonisolated static let plugin = "whatsapp-desk"

    /// Whether the gateway has the plugin on. False until it has said so.
    public private(set) var isAvailable = false
    public private(set) var isReading = false
    public private(set) var reading: Reading?
    public private(set) var failure: String?

    private let auth: @MainActor () -> AuthSession?
    private let channel: @MainActor () -> JSONRPCChannel?
    private let now: @MainActor () -> Date
    /// The connection the plugin was last found over, and the one being asked.
    @ObservationIgnored private weak var foundOver: JSONRPCChannel?
    @ObservationIgnored private weak var asking: JSONRPCChannel?
    @ObservationIgnored private var turn = 0

    init(
        auth: @escaping @MainActor () -> AuthSession?, channel: @escaping @MainActor () -> JSONRPCChannel?,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.auth = auth
        self.channel = channel
        self.now = now
    }

    /// Asks Hermes which plugins are on for the Bot: once a connection when it's there, again on
    /// each call until then.
    public func check() async {
        guard let auth = auth(), let channel = channel(), asking !== channel, foundOver !== channel else { return }
        asking = channel
        defer { if asking === channel { asking = nil } }
        struct Plugin: Decodable {
            let name: String?
            let hasAPI: Bool?
            enum CodingKeys: String, CodingKey {
                case name
                case hasAPI = "has_api"
            }
        }
        // Not knowing leaves it as it was: an optional page is no reason for an error.
        guard let data = try? await auth.raw(path: Self.path("/api/dashboard/plugins"), method: "GET"),
            let plugins = try? JSONDecoder().decode([Plugin].self, from: data), self.channel() === channel
        else { return }
        let found = plugins.contains { $0.name == Self.plugin && $0.hasAPI == true }
        foundOver = found ? channel : nil
        if isAvailable != found { isAvailable = found }
    }

    /// Reads the status now. A failure replaces the numbers, so old ones are never taken for new.
    public func refresh() async {
        guard !isReading, let auth = auth() else { return }
        turn += 1
        let turn = turn
        isReading = true
        // Its own task: the page's ends when the link drops, which isn't a failure to show.
        let result = await Task { await Self.read(auth) }.value
        guard turn == self.turn else { return }
        isReading = false
        switch result {
        case .success(let status):
            reading = Reading(status: status, at: now())
            failure = nil
        case .failure(let problem):
            reading = nil
            failure = problem.words
        }
    }

    /// Forgets what was read, when its page closes; an answer on its way is dropped too.
    public func clear() {
        turn += 1
        isReading = false
        reading = nil
        failure = nil
    }

    private struct Problem: Error {
        let words: String
    }

    private nonisolated static func read(_ auth: AuthSession) async -> Result<WhatsAppStatus, Problem> {
        do {
            switch WhatsAppStatus.read(
                try await auth.raw(path: path("/api/plugins/\(plugin)/status"), method: "GET"))
            {
            case .status(let status): return .success(status)
            case .refused(let refusal): return .failure(Problem(words: words(for: refusal)))
            case .unreadable:
                return .failure(
                    Problem(
                        words: String(
                            localized: "This version of iolite can't read the status. Update iolite or the plugin.")))
            }
        } catch {
            return .failure(Problem(words: await words(for: error, on: auth.gateway)))
        }
    }

    private nonisolated static func words(for refusal: WhatsAppStatus.Refusal) -> String {
        switch refusal {
        case .busy: String(localized: "The status was read several times just now. Wait a minute, then try again.")
        case .unavailable:
            String(localized: "The gateway couldn't read the status. This doesn't say whether WhatsApp is working.")
        case .profileOnly: String(localized: "The gateway gives this status only to the WhatsApp Bot's own profile.")
        }
    }

    private static func words(for error: any Error, on gateway: GatewayAddress) -> String {
        guard case .http(let status, let message) = error as? GatewayError else {
            return AppModel.describe(error, for: gateway)
        }
        if let refusal = message.flatMap(WhatsAppStatus.Refusal.init) { return words(for: refusal) }
        switch status {
        case 404: return String(localized: "The WhatsApp status plugin isn't on for this Bot. Turn it on in Hermes.")
        case 500...: return String(localized: "The status didn't come back. The gateway may be busy or restarting.")
        default: return AppModel.describe(error, for: gateway)
        }
    }

    private nonisolated static func path(_ route: String) -> String { "\(route)?profile=\(profile)" }
}

extension AppModel {
    /// The status of the WhatsApp Bot, and `nil` for every other Bot and every room.
    public func whatsAppDesk(for contact: Contact) -> WhatsAppDesk? {
        let bot = owner(of: contact)
        guard bot.kind == .agent, (bot.details?.profile ?? bot.botID) == WhatsAppDesk.profile else { return nil }
        if let desk = whatsApp { return desk }
        let desk = WhatsAppDesk(auth: { [weak self] in self?.auth }, channel: { [weak self] in self?.channel })
        whatsApp = desk
        return desk
    }
}
