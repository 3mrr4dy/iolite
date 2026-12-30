#if os(iOS)
    import Foundation

    /// A phone attached to a single authenticated deployment. The deployment owns
    /// HTTP credentials. Hermes still issues a single-use ticket for each socket.
    extension AppModel {
        /// Only for an account the server has just named (`PhoneLaunch.verified`): this connects as it,
        /// and its unsent messages go out. `kept`: its chats, when they've been read already.
        public static func connectedPhone(
            address: GatewayAddress, account: String, provider: String,
            transport: any HTTPTransport, session: URLSession, kept: PhoneCache? = nil
        ) async throws -> AppModel {
            guard address.baseURL.scheme == "https", !account.isEmpty else { throw GatewayError.signInRequired }
            // Never display or send a draft restored from another account, even briefly while the
            // roster loads.
            let scope = try PhoneCacheScope.id(address: address, account: account, provider: provider)
            guard let defaults = UserDefaults(suiteName: "phone." + scope) else { throw GatewayError.signInRequired }
            let store = PhoneSessionStore()
            let model = AppModel(
                tokenStore: store, http: transport, defaults: defaults,
                cache: PhoneCacheScope.cache(scope),
                draftsDirectory: Drafts.deviceDirectory.appending(path: scope),
                lockStore: KeychainAppLockStore(),
                makeSocket: { url in URLSessionWebSocket(url: url, session: session) },
                makeScreenSocket: { url in URLSessionScreenSocket(url: url, session: session) })
            // Complete the ordinary restoration gate. No bearer credentials are
            // read from another app or written for cookie-backed connections.
            await model.restore()
            let saved =
                model.gateways.first { $0.address == address }
                ?? SavedGateway(address: address, name: "Hermes", notifies: false)
            model.gateways = [saved]
            model.gatewayList.save(model.gateways)
            model.gatewayList.activeAddress = address
            model.gatewayInput = address.baseURL.absoluteString
            let read: PhoneCache
            if let kept, kept.scope == scope {
                read = kept
            } else {
                read = await PhoneCache.load(scope: scope, address: address, from: model.cache)
            }
            if let snapshot = read.snapshot(for: scope) { model.show(snapshot) }
            let identity = TokenSet(
                accessToken: "", refreshToken: "", expiresAt: .distantFuture,
                provider: provider, userID: account)
            let auth = AuthSession(
                gateway: address, tokens: identity, store: store, http: transport,
                renewal: { _ in throw GatewayError.signInRequired })
            model.begin(auth)
            return model
        }
    }

    /// Cookies are kept by the origin-bound transport. Empty account metadata
    /// must never be saved or later mistaken for a native bearer credential.
    private struct PhoneSessionStore: TokenStore {
        func load(for gateway: GatewayAddress) throws -> TokenSet? { nil }
        func save(_ tokens: TokenSet, for gateway: GatewayAddress) throws {}
        func delete(for gateway: GatewayAddress) throws {}
    }
#endif
