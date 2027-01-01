import CryptoKit
import Foundation

/// A phone attached to a single authenticated deployment. The deployment owns
/// HTTP credentials. Hermes still issues a single-use ticket for each socket.
extension AppModel {
    #if os(iOS)
        /// `gatewayID`: the deployment's own ID for the gateway it puts the phone through to.
        public static func connectedPhone(
            address: GatewayAddress, account: String, provider: String, gatewayID: String,
            transport: any HTTPTransport, session: URLSession
        ) async throws -> AppModel {
            try await phone(
                PhoneOwner(address: address, provider: provider, account: account, gatewayID: gatewayID),
                in: PhoneStorage(), transport: transport, lockStore: KeychainAppLockStore(),
                movePin: Bundle.main.object(forInfoDictionaryKey: "IOLITE_DRAFT_MOVE") as? String,
                makeSocket: { url in URLSessionWebSocket(url: url, session: session) },
                makeScreenSocket: { url in URLSessionScreenSocket(url: url, session: session) })
        }

        /// The server ended this phone's sign-in, or a new one is taking its place: what each account
        /// kept for it waits for that account, and nothing it was sending goes out by itself.
        public static func phoneSignInEnded(at address: GatewayAddress) {
            phoneSignInEnded(at: address, in: PhoneStorage())
        }

        /// Remember only the last confirmed address change. The new server
        /// must still authenticate and match the deployment pinned in the app.
        public static func recordPhoneMove(from previous: GatewayAddress, to next: GatewayAddress) {
            PhoneStorage().rememberMove(from: previous, to: next)
        }

        /// Explicit sign-out deletes what this phone kept for this server, connected or not.
        public static func forgetPhone(at address: GatewayAddress) { forgetPhone(at: address, in: PhoneStorage()) }
    #endif

    static func phone(
        _ owner: PhoneOwner, in storage: PhoneStorage, transport: any HTTPTransport,
        lockStore: (any AppLockStore)? = nil, movePin: String? = nil,
        makeSocket: @escaping GatewayConnector.SocketFactory,
        makeScreenSocket: @escaping ScreenSocketFactory = { URLSessionScreenSocket(url: $0) }
    ) async throws -> AppModel {
        guard owner.address.baseURL.scheme == "https", owner.account.nonBlank != nil else {
            throw GatewayError.signInRequired
        }
        // Two accounts may share an HTTPS origin. Never display or send a draft
        // restored from another account, even briefly while the roster loads.
        let scope = try storage.scope(for: owner)
        guard let defaults = storage.defaults(scope) else { throw GatewayError.signInRequired }
        if !owner.isConfirmed, defaults.bool(forKey: PhoneStorage.heldKey) {
            forget(scope, defaults, at: owner.address, in: storage)
        }
        let model = phoneModel(
            scope, defaults, in: storage, transport: transport, lockStore: lockStore, makeSocket: makeSocket,
            makeScreenSocket: makeScreenSocket)
        // Complete the ordinary restoration gate. No bearer credentials are
        // read from another app or written for cookie-backed connections.
        async let loading = model.cache.readForLaunch(for: owner.address)
        await model.restore()
        let snapshot = await loading
        // Signed out meanwhile: what was just deleted isn't made again.
        try Task.checkCancellation()
        do {
            try storage.restoreMove(for: owner, scope: scope, pin: movePin)
        } catch {
            // Signing in should still work. Keep both files intact if they conflict.
            model.drafts.leftOnPreviousServer = true
        }
        storage.note(scope, of: owner)
        model.keepsWorkForOwner = owner.isConfirmed
        model.drafts.holdsOutbox = defaults.bool(forKey: PhoneStorage.heldKey)
        model.drafts.outboxHeld = { defaults.removeObject(forKey: PhoneStorage.heldKey) }
        model.showPhone(owner, transport: transport, snapshot: snapshot)
        return model
    }

    static func phoneSignInEnded(at address: GatewayAddress, in storage: PhoneStorage) {
        for scope in storage.scopes(at: address) {
            guard let defaults = storage.defaults(scope) else { continue }
            if defaults.bool(forKey: PhoneStorage.unconfirmedKey) {
                // Whoever signs in next can't be told from who this was.
                forget(scope, defaults, at: address, in: storage)
            } else {
                defaults.set(true, forKey: PhoneStorage.heldKey)
            }
        }
    }

    static func forgetPhone(at address: GatewayAddress, in storage: PhoneStorage) {
        storage.cancelMove(to: address)
        for scope in storage.scopes(at: address) {
            guard let defaults = storage.defaults(scope) else { continue }
            forget(scope, defaults, at: address, in: storage)
        }
        storage.forgetScopes(at: address)
    }

    /// Signs out as from a connected phone, with nobody to tell.
    private static func forget(
        _ scope: String, _ defaults: UserDefaults, at address: GatewayAddress, in storage: PhoneStorage
    ) {
        let transport = NoTransport()
        let model = phoneModel(
            scope, defaults, in: storage, transport: transport, lockStore: nil,
            makeSocket: { _ in throw GatewayError.disconnected },
            makeScreenSocket: { URLSessionScreenSocket(url: $0) })
        model.setForeground(false)
        model.showPhone(PhoneOwner(address: address, provider: "", account: "", gatewayID: ""), transport: transport)
        model.signOut()
        storage.delete(scope)
    }

    private static func phoneModel(
        _ scope: String, _ defaults: UserDefaults, in storage: PhoneStorage, transport: any HTTPTransport,
        lockStore: (any AppLockStore)?, makeSocket: @escaping GatewayConnector.SocketFactory,
        makeScreenSocket: @escaping ScreenSocketFactory
    ) -> AppModel {
        AppModel(
            tokenStore: PhoneSessionStore(), http: transport, defaults: defaults,
            cache: OfflineCache(directory: storage.cache(scope)), draftsDirectory: storage.drafts(scope),
            lockStore: lockStore, makeSocket: makeSocket, makeScreenSocket: makeScreenSocket)
    }

    private func showPhone(
        _ owner: PhoneOwner, transport: any HTTPTransport, snapshot: OfflineCache.Snapshot? = nil
    ) {
        let address = owner.address
        let saved =
            gateways.first { $0.address == address } ?? SavedGateway(address: address, name: "Hermes", notifies: false)
        gateways = [saved]
        gatewayList.save(gateways)
        gatewayList.activeAddress = address
        gatewayInput = address.baseURL.absoluteString
        if let snapshot { applyCache(snapshot) }
        let identity = TokenSet(
            accessToken: "", refreshToken: "", expiresAt: .distantFuture, provider: owner.provider,
            userID: owner.account)
        begin(
            AuthSession(
                gateway: address, tokens: identity, store: tokenStore, http: transport,
                renewal: { _ in throw GatewayError.signInRequired }))
    }

    /// The sign-in ended by itself. What its owner hadn't sent stays on this device, for them alone.
    func keepWorkForOwner(of gateway: GatewayAddress) {
        defaults.set(true, forKey: PhoneStorage.heldKey)
        leave(forgetting: false)
        session = .signedOut
        problem = GatewayError.signInRequired.errorDescription
        problemCode = .signIn(GatewayError.signInRequired)
        gatewayInput = gateway.baseURL.absoluteString
    }

    /// Makes way for a new sign-in on this phone: saves what's here and never writes again, so an
    /// answer still on its way can't change what the next sign-in reads.
    public func letGo() { leave(forgetting: false) }

    /// Connected after it was no longer wanted: saves nothing, as it may all have been deleted since.
    public func abandon() {
        auth = nil
        drafts.abandon()
        leave(forgetting: false)
    }
}

/// Whose phone this is, as `GET /api/auth/me` and the deployment's gateway list answered.
struct PhoneOwner {
    let address: GatewayAddress
    let provider: String
    let account: String
    let gatewayID: String

    /// A user ID means something only beside the provider that gave it. Without one, the next
    /// sign-in can't be known to be the same person.
    var isConfirmed: Bool { provider.nonBlank != nil && account.nonBlank != nil && gatewayID.nonBlank != nil }
}

/// What the phone keeps apart for each owner.
struct PhoneStorage {
    /// What waits to be sent needs your word first (`Drafts.holdsOutbox`).
    static let heldKey = "phoneWorkHeld"
    static let unconfirmedKey = "phoneOwnerUnconfirmed"
    static let gatewayKey = "phoneGatewayID"
    static let listKey = "PhoneAccounts"

    var draftsRoot = Drafts.deviceDirectory
    var cacheRoot = URL.cachesDirectory.appending(path: "UsualBot", directoryHint: .isDirectory)
    var list = UserDefaults.standard
    var prefix = "phone."

    func drafts(_ scope: String) -> URL { draftsRoot.appending(path: scope, directoryHint: .isDirectory) }
    func cache(_ scope: String) -> URL { cacheRoot.appending(path: scope, directoryHint: .isDirectory) }
    func defaults(_ scope: String) -> UserDefaults? { UserDefaults(suiteName: prefix + scope) }

    private func moveKey(_ address: GatewayAddress) -> String { prefix + "previous." + address.fileName }

    func rememberMove(from previous: GatewayAddress, to next: GatewayAddress) {
        list.set(previous.baseURL.absoluteString, forKey: moveKey(next))
    }

    func cancelMove(to address: GatewayAddress) {
        list.removeObject(forKey: moveKey(address))
    }

    /// The private and public origins must be a pair the installer verified
    /// against this exact gateway. Matching user names on two servers is insufficient.
    @MainActor func restoreMove(for owner: PhoneOwner, scope: String, pin: String?) throws {
        guard let origin = list.string(forKey: moveKey(owner.address)) else { return }
        defer { cancelMove(to: owner.address) }
        guard owner.isConfirmed, let pin, pin.count == 64,
            let previous = try? GatewayAddress(parsing: origin), previous != owner.address,
            previous.baseURL.scheme == "https", owner.address.baseURL.scheme == "https",
            previous.baseURL.host?.hasSuffix(".ts.net") == true,
            previous.baseURL.absoluteString == origin
        else { return }
        let pair = [origin, owner.address.baseURL.absoluteString, owner.gatewayID].joined(separator: "\n")
        guard SHA256.hash(data: Data(pair.utf8)).map({ String(format: "%02x", $0) }).joined() == pin else { return }
        let source = PhoneOwner(
            address: previous, provider: owner.provider, account: owner.account, gatewayID: owner.gatewayID)
        let old = try self.scope(for: source)
        guard old != scope, let settings = defaults(old), settings.bool(forKey: Self.heldKey),
            !settings.bool(forKey: Self.unconfirmedKey)
        else { return }
        // Releases before gateway IDs were stored still used a provider + account scope.
        if let used = settings.string(forKey: Self.gatewayKey), used != owner.gatewayID { return }
        try Drafts.moveHeldFile(
            from: drafts(old).appending(path: previous.fileName),
            to: drafts(scope).appending(path: owner.address.fileName))
    }

    /// The first gateway an account used here keeps the name earlier versions gave its data. Another
    /// one behind the same address has Bots of its own, so it gets its own.
    func scope(for owner: PhoneOwner) throws -> String {
        let account = [owner.address.baseURL.absoluteString, owner.provider, owner.account]
        let first = try Self.hash(account)
        guard owner.isConfirmed, let used = defaults(first)?.string(forKey: Self.gatewayKey), used != owner.gatewayID
        else { return first }
        return try Self.hash(account + [owner.gatewayID])
    }

    private static func hash(_ parts: [String]) throws -> String {
        SHA256.hash(data: try JSONEncoder().encode(parts)).map { String(format: "%02x", $0) }.joined()
    }

    func note(_ scope: String, of owner: PhoneOwner) {
        defaults(scope)?.set(owner.gatewayID, forKey: Self.gatewayKey)
        defaults(scope)?.set(!owner.isConfirmed, forKey: Self.unconfirmedKey)
        var known = list.dictionary(forKey: Self.listKey) as? [String: [String]] ?? [:]
        let here = known[owner.address.fileName] ?? []
        guard !here.contains(scope) else { return }
        known[owner.address.fileName] = here + [scope]
        list.set(known, forKey: Self.listKey)
    }

    /// Every account with something kept for `address`, those from before the list included: their
    /// files carry the address's name.
    func scopes(at address: GatewayAddress) -> [String] {
        let known = list.dictionary(forKey: Self.listKey) as? [String: [String]] ?? [:]
        let files = FileManager.default
        let found = [draftsRoot, cacheRoot].flatMap { root in
            ((try? files.contentsOfDirectory(atPath: root.path)) ?? []).filter {
                $0.count == 64 && $0.allSatisfy(\.isHexDigit)
                    && files.fileExists(atPath: root.appending(path: $0).appending(path: address.fileName).path)
            }
        }
        return Set((known[address.fileName] ?? []) + found).sorted()
    }

    func forgetScopes(at address: GatewayAddress) {
        var known = list.dictionary(forKey: Self.listKey) as? [String: [String]] ?? [:]
        known[address.fileName] = nil
        list.set(known, forKey: Self.listKey)
    }

    func delete(_ scope: String) {
        OfflineCache(directory: cache(scope)).deleteAll()
        try? FileManager.default.removeItem(at: drafts(scope))
        for key in [Self.heldKey, Self.unconfirmedKey, Self.gatewayKey] { defaults(scope)?.removeObject(forKey: key) }
    }
}

private struct NoTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw GatewayError.disconnected }
}

/// Cookies are kept by the origin-bound transport. Empty account metadata
/// must never be saved or later mistaken for a native bearer credential.
private struct PhoneSessionStore: TokenStore {
    func load(for gateway: GatewayAddress) throws -> TokenSet? { nil }
    func save(_ tokens: TokenSet, for gateway: GatewayAddress) throws {}
    func delete(for gateway: GatewayAddress) throws {}
}
