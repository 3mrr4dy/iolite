import Foundation
import Synchronization
import Testing

@testable import HermesKit

/// Which account's chats an iPhone launch may use: only the one the server names.
struct PhoneLaunchTests {
    private struct Offline: Error {}

    @Test func theChatsKeptComeBackOnceTheServerNamesTheSameAccount() async throws {
        let (identity, kept) = try await PhoneLaunch.verified(
            remembered: "ada", preload: { "\($0)'s chats" }, identify: { "ada" })
        #expect(identity == "ada")
        #expect(kept == "ada's chats")
    }

    @Test func anotherAccountNeverGetsTheChatsKept() async throws {
        let (identity, kept) = try await PhoneLaunch.verified(
            remembered: "ada", preload: { "\($0)'s chats" }, identify: { "grace" })
        #expect(identity == "grace")
        #expect(kept == nil)
    }

    @Test func aServerOutOfReachGivesNothing() async {
        await #expect(throws: Offline.self) {
            _ = try await PhoneLaunch.verified(
                remembered: "ada", preload: { "\($0)'s chats" },
                identify: { throw Offline() } as @Sendable () async throws -> String)
        }
    }

    @Test func nothingIsReadWithoutAnAccountFromLastTime() async throws {
        let reads = Mutex(0)
        let (identity, kept) = try await PhoneLaunch.verified(
            remembered: String?.none,
            preload: { name -> String? in
                reads.withLock { $0 += 1 }
                return name
            }, identify: { "ada" })
        #expect(identity == "ada")
        #expect(kept == nil)
        #expect(reads.withLock { $0 } == 0)
    }

    /// The two run together: the server's answer here waits for the read to have started.
    @Test func theChatsAreReadWhileTheServerIsAsked() async throws {
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let (_, kept) = try await PhoneLaunch.verified(
            remembered: "ada",
            preload: { name -> String? in
                start.finish()
                return name
            },
            identify: {
                for await _ in started {}
                return "ada"
            })
        #expect(kept == "ada")
    }

    @Test func eachAccountHasItsOwnPlace() throws {
        let address = try GatewayAddress(parsing: "https://hermes.example.com")
        let other = try GatewayAddress(parsing: "https://other.example.com")
        let ada = try PhoneCacheScope.id(address: address, account: "ada", provider: "basic")
        #expect(ada == (try PhoneCacheScope.id(address: address, account: "ada", provider: "basic")))
        #expect(ada != (try PhoneCacheScope.id(address: address, account: "grace", provider: "basic")))
        #expect(ada != (try PhoneCacheScope.id(address: address, account: "ada", provider: "other")))
        #expect(ada != (try PhoneCacheScope.id(address: other, account: "ada", provider: "basic")))
    }

    @Test func aCopyOpensOnlyForTheAccountItWasKeptFor() async throws {
        let folder = URL.temporaryDirectory.appending(path: "phone-launch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let address = try GatewayAddress(parsing: "https://hermes.example.com")
        let cache = OfflineCache(directory: folder)
        let snapshot = OfflineCache.Snapshot(contacts: [], threads: [:])
        try cache.save(snapshot, for: address)
        let kept = await PhoneCache.load(scope: "ada", address: address, from: cache)
        #expect(kept.snapshot(for: "ada") == snapshot)
        #expect(kept.snapshot(for: "grace") == nil)
    }

    @Test func retriesSlowDownAndKeepGoing() {
        #expect(PhoneLaunch.retryDelay(after: 1) == .seconds(2))
        #expect(PhoneLaunch.retryDelay(after: 3) == .seconds(8))
        #expect(PhoneLaunch.retryDelay(after: 5) == .seconds(30))
        #expect(PhoneLaunch.retryDelay(after: 500) == .seconds(30))
    }
}
