import CryptoKit
import Foundation

/// What this device kept for one account, read while the server is still asked whose sign-in this
/// is. Opaque, so nothing can show it before `AppModel.connectedPhone` has matched its account.
public struct PhoneCache: Sendable {
    let scope: String
    let snapshot: OfflineCache.Snapshot?

    /// Reads it away from the main thread: a long chat's takes a while on a phone.
    public static func load(address: GatewayAddress, account: String, provider: String) async -> PhoneCache? {
        guard let scope = try? PhoneCacheScope.id(address: address, account: account, provider: provider) else {
            return nil
        }
        return await load(scope: scope, address: address, from: PhoneCacheScope.cache(scope))
    }

    static func load(scope: String, address: GatewayAddress, from cache: OfflineCache) async -> PhoneCache {
        await Task.detached(priority: .userInitiated) {
            PhoneCache(scope: scope, snapshot: cache.load(for: address))
        }.value
    }

    /// The chats, for the account they were kept for and no other.
    func snapshot(for scope: String) -> OfflineCache.Snapshot? { scope == self.scope ? snapshot : nil }
}

/// Each account's own place on this device. Two accounts may share an HTTPS origin.
enum PhoneCacheScope {
    static func id(address: GatewayAddress, account: String, provider: String) throws -> String {
        SHA256.hash(data: try JSONEncoder().encode([address.baseURL.absoluteString, provider, account]))
            .map { String(format: "%02x", $0) }.joined()
    }

    static func cache(_ scope: String) -> OfflineCache {
        OfflineCache(directory: URL.cachesDirectory.appending(path: "UsualBot/" + scope))
    }
}

/// Opening the iPhone app: the server says who is signed in before any account's chats are shown
/// or its unsent messages can go out.
public enum PhoneLaunch {
    /// Asks the server while `preload` reads what was kept for the account of last time. That comes
    /// back only when the server names the same account; otherwise it's dropped unseen.
    public static func verified<Identity: Equatable & Sendable, Kept: Sendable>(
        remembered: Identity?, preload: @escaping @Sendable (Identity) async -> Kept?,
        identify: @Sendable () async throws -> Identity
    ) async throws -> (identity: Identity, kept: Kept?) {
        async let early = Self.read(remembered, with: preload)
        let identity = try await identify()
        try Task.checkCancellation()
        guard identity == remembered else { return (identity, nil) }
        return (identity, await early)
    }

    private static func read<Identity: Sendable, Kept: Sendable>(
        _ remembered: Identity?, with preload: @Sendable (Identity) async -> Kept?
    ) async -> Kept? {
        guard let remembered else { return nil }
        return await preload(remembered)
    }

    /// How long to wait before asking a server out of reach again: 2 s, then longer, up to 30.
    public static func retryDelay(after failures: Int) -> Duration {
        .seconds(min(30, 1 << min(max(failures, 1), 5)))
    }
}
