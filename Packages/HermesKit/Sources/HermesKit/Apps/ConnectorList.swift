import Foundation
import Observation

/// The apps an agent can connect through the Nous Portal (Hermes's hosted connectors, such as
/// Gmail or Slack), apart from its MCP servers. The accounts belong to the Nous Portal sign-in of the
/// agent's profile, and the agent uses them through Hermes's own tools. Everything goes through
/// the dashboard socket's `connectors.*` methods with an account owner.
@MainActor
@Observable
public final class ConnectorList {
    public enum Phase: Equatable {
        case loading
        case ready
        /// This gateway or profile has no hosted connectors (no Nous Portal account).
        case unavailable
        case failed(String)
    }

    public struct Connector: Identifiable, Equatable, Sendable {
        public var id: String { slug }
        public let slug: String
        public let name: String
        public let summary: String?
        public internal(set) var isConnected: Bool
        /// The vendor's words when the account needs attention.
        public internal(set) var statusReason: String?
        /// The catalog's own word for its kind, such as `developer-tools`.
        public var category: String? = nil
        /// The accounts signed in to it. Retired ones are left out. Empty for a connected app means
        /// Hermes didn't list them, so they can't be changed one by one.
        public internal(set) var accounts: [ConnectorAccount] = []

        /// Whether it takes more than one. `nil`: the gateway doesn't say.
        public var takesSeveral: Bool? = nil

        public var accountIDs: [String] { accounts.map(\.id) }
        public var lapsedAccounts: [ConnectorAccount] { accounts.filter(\.hasLapsed) }
        /// Connected, or signed in once and needing it again. A first sign-in never finished isn't.
        public var isYours: Bool { isConnected || accounts.contains { !$0.isUnfinished } }
        public var needsSignIn: Bool { isYours && (!isConnected || !lapsedAccounts.isEmpty) }
        /// With several accounts it's a choice, made in its sheet.
        public var canReconnect: Bool { needsSignIn && accounts.count <= 1 }
    }

    /// A connect under way, or why the last one didn't finish.
    public enum Connecting: Equatable, Sendable {
        case starting
        /// The vendor's page is open; Hermes reports when you're done.
        case waiting
        /// Hermes says you're done, and its list has to show the account.
        case checking
        case failed(String)
    }

    public let profile: String
    public private(set) var phase: Phase = .loading
    public internal(set) var connectors: [Connector] = []
    /// Sign-ins under way, and failed ones until they're tried again or dismissed. Two accounts of
    /// one app each have their own.
    public internal(set) var signIns: [SignIn] = []
    /// Apps with an account being renamed or removed.
    public internal(set) var changing: Set<Connector.ID> = []
    /// What each app's tool catalog holds, once asked for.
    public internal(set) var catalogs: [Connector.ID: ToolCatalog] = [:]
    /// What just happened, when it's worth saying.
    public internal(set) var notice: String?
    public internal(set) var problem: String?
    /// The app `notice` and `problem` are about.
    public internal(set) var messageID: Connector.ID?

    let channel: @MainActor () -> JSONRPCChannel?
    let pollInterval: Duration
    /// The latest read of each app's tools.
    @ObservationIgnored var catalogReads: [Connector.ID: UUID] = [:]
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    /// Goes up with each change made here: a list read before it is out of date.
    @ObservationIgnored private var generation = 0
    /// The demo connects without a gateway.
    var isDemo = false

    init(profile: String, channel: @escaping @MainActor () -> JSONRPCChannel?, pollInterval: Duration = .seconds(2)) {
        self.profile = profile
        self.channel = channel
        self.pollInterval = pollInterval
    }

    var owner: JSONValue { ["type": "account"] }

    /// Reloads the apps and which are connected. Keeps the old list if the reload fails.
    public func refresh() async {
        guard !isDemo else { return }
        if let refreshing { return await refreshing.value }
        // Its own task: a page that closes mustn't leave the list half read for the next one.
        let task = Task {
            var read: Int
            var asked: JSONRPCChannel?
            repeat {
                read = generation
                asked = channel()
                await load()
            } while read != generation || asked !== channel()
            refreshing = nil
        }
        refreshing = task
        await task.value
    }

    /// After a change: a list being read now is from before it, so it's read again.
    func reload() async {
        generation += 1
        await refresh()
    }

    private func load() async {
        guard let channel = channel() else { return }
        let read = generation
        do {
            let listed = try await channel.call(
                "connectors.list", params: ["owner": owner, "profile": .string(profile)], timeout: .seconds(45))
            guard listed["available"]?.boolValue == true else {
                guard isCurrent(channel, read) else { return }
                connectors = []
                phase = .unavailable
                return
            }
            async let catalog = try? channel.call("connectors.catalog", params: ["profile": .string(profile)])
            async let accounts = try? channel.call("connectors.accounts", params: ["profile": .string(profile)])
            let merged = Self.merge(listed: listed, catalog: await catalog, accounts: await accounts)
            guard isCurrent(channel, read) else { return }
            if merged != connectors { connectors = merged }
            phase = .ready
        } catch GatewayError.rpc(code: 4031, _) {
            guard isCurrent(channel, read) else { return }
            connectors = []
            phase = .unavailable
        } catch {
            if phase != .ready { phase = .failed(ConnectorErrors.describe(error)) }
        }
    }

    private func isCurrent(_ channel: JSONRPCChannel, _ read: Int) -> Bool {
        self.channel() === channel && read == generation
    }

    /// The catalog names every app on offer; the list says which are connected. Connected first.
    static func merge(listed: JSONValue, catalog: JSONValue?, accounts: JSONValue?) -> [Connector] {
        var rows: [String: (connected: Bool?, reason: String?)] = [:]
        if case .array(let items) = listed["connectors"] {
            for item in items {
                guard let slug = item["connector"]?.stringValue?.lowercased(), item["enabled"]?.boolValue != false
                else { continue }
                rows[slug] = (item["connected"]?.boolValue, item["status_reason"]?.stringValue?.nonBlank)
            }
        }
        let signedIn = ConnectorAccount.bySlug(accounts)
        var entries: [(slug: String, name: String, summary: String?, category: String?, takesSeveral: Bool?)] = []
        var named: Set<String> = []
        if case .array(let items) = catalog?["connectors"] {
            for item in items {
                guard let slug = item["slug"]?.stringValue?.lowercased(), named.insert(slug).inserted
                else { continue }
                entries.append(
                    (
                        slug, item["name"]?.stringValue?.nonBlank ?? ConnectionRequest.Target.title(for: slug),
                        item["description"]?.stringValue?.nonBlank, item["category"]?.stringValue?.nonBlank,
                        item["multiple_accounts"]?.boolValue
                    ))
            }
        }
        for slug in Set(rows.keys).union(signedIn.keys) where named.insert(slug).inserted {
            entries.append((slug, ConnectionRequest.Target.title(for: slug), nil, nil, nil))
        }
        let connectors = entries.map { entry in
            let accounts = signedIn[entry.slug] ?? []
            return Connector(
                slug: entry.slug, name: entry.name, summary: entry.summary,
                isConnected: rows[entry.slug]?.connected ?? accounts.contains(where: \.isActive),
                statusReason: rows[entry.slug]?.reason, category: entry.category, accounts: accounts,
                takesSeveral: entry.takesSeveral)
        }
        return connectors.sorted { ($0.isConnected ? 0 : 1, $0.name) < ($1.isConnected ? 0 : 1, $1.name) }
    }

    public func clearMessages() {
        notice = nil
        problem = nil
        messageID = nil
    }

    #if DEBUG
        /// The demo's apps.
        func showDemo(_ connectors: [Connector]) {
            isDemo = true
            self.connectors = connectors.map {
                var connector = $0
                if connector.isConnected, connector.accounts.isEmpty { connector.accounts = [.demo(connector.slug)] }
                return connector
            }
            phase = .ready
        }
    #endif
}
