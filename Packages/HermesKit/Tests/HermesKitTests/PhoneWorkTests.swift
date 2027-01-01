import CryptoKit
import Foundation
import Testing

@testable import HermesKit

/// What the phone keeps of your unsent work when a sign-in ends, and for whom (`PhoneConnection.swift`).
@MainActor
struct PhoneWorkTests {
    private let server = try! GatewayAddress(parsing: "https://bot.example.ts.net")
    private let other = try! GatewayAddress(parsing: "https://chat.example.com")

    /// A phone of its own. Each `connect` is a launch or a new sign-in: nothing is shared but the disk.
    private struct Phone {
        let storage: PhoneStorage
        let root: URL
        let name = UUID().uuidString

        init() {
            root = URL.temporaryDirectory.appending(path: "phone-" + name, directoryHint: .isDirectory)
            storage = PhoneStorage(
                draftsRoot: root.appending(path: "drafts"), cacheRoot: root.appending(path: "cache"),
                list: UserDefaults(suiteName: "phone-list-" + name)!, prefix: "phone-\(name).")
        }

        func clean() {
            let known = storage.list.dictionary(forKey: PhoneStorage.listKey) as? [String: [String]] ?? [:]
            for scope in Set(known.values.joined()) {
                storage.defaults(scope)?.removePersistentDomain(forName: storage.prefix + scope)
            }
            storage.list.removePersistentDomain(forName: "phone-list-" + name)
            try? FileManager.default.removeItem(at: root)
        }

        func owner(
            _ address: GatewayAddress, _ account: String = "sam", provider: String = "basic", gateway: String = "g1"
        ) -> PhoneOwner {
            PhoneOwner(address: address, provider: provider, account: account, gatewayID: gateway)
        }

        /// `status`: what the server answers every request with.
        @MainActor func connect(_ owner: PhoneOwner, status: Int = 503, pin: String? = nil) async throws -> AppModel {
            try await AppModel.phone(
                owner, in: storage, transport: ScriptedHTTP { _ in (status, "{}") }, movePin: pin,
                makeSocket: { _ in FakeSocket() })
        }

        var files: [String] {
            let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects ?? []
            return all.compactMap { ($0 as? URL)?.lastPathComponent }.filter { $0.hasSuffix(".json") }
        }
    }

    private let waiting = [
        QueuedMessage(id: "q1", text: "First", outbox: .sending),
        QueuedMessage(id: "q2", text: "Second", outbox: .waiting),
    ]

    private func write(in model: AppModel) {
        model.drafts["scout"] = "Half a thought"
        model.drafts.keep(.init(text: "Follow up"), for: "scout/report")
        model.drafts[outbox: "scout"] = waiting
    }

    private func isEmpty(_ model: AppModel) -> Bool {
        model.drafts["scout"].isEmpty && model.drafts[outbox: "scout"].isEmpty
            && model.drafts.words(for: "scout/report").text.isEmpty
    }

    private func waitUntilSignedOut(_ model: AppModel) async {
        for _ in 0..<500 where model.session != .signedOut {
            // sleep-ok: the link asks for its ticket off the main thread
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func aCacheIsReadyOnFirstDisplayForItsOwnerOnly() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let owner = phone.owner(server)
        let scope = try phone.storage.scope(for: owner)
        let cache = OfflineCache(directory: phone.storage.cache(scope))
        let contact = Contact(id: "scout", name: "Scout", details: AgentDetails(profile: "scout"))
        let state = ThreadState(history: [HistoryMessage(role: "assistant", text: "Last reply")], running: false)
        let thread = CachedThread(state: state, lastViewed: nil, unreadCount: 1)
        try cache.save(.init(contacts: [contact], threads: ["scout": thread]), for: server)
        let otherUser = try await phone.connect(phone.owner(server, "other"))
        #expect(otherUser.contacts.isEmpty)
        #expect(otherUser.threads["scout"] == nil)
        otherUser.letGo()
        let back = try await phone.connect(owner)
        #expect(back.contacts.map(\.id) == ["scout"])
        #expect(back.threads["scout"]?.state.items.last?.content == .assistant("Last reply"))
        back.letGo()
        AppModel.forgetPhone(at: server, in: phone.storage)
        #expect(cache.load(for: server) == nil)
    }

    @Test func anExpiredSignInKeepsUnsentWorkForTheSameAccountAlone() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let model = try await phone.connect(phone.owner(server))
        write(in: model)
        model.signInEnded(on: server)
        #expect(model.session == .signedOut)
        #expect(model.auth == nil)
        // Out of sight at once.
        #expect(isEmpty(model))

        for stranger in [
            phone.owner(server, "alex"), phone.owner(server, provider: "google"), phone.owner(other),
            phone.owner(server, gateway: "g2"),
        ] {
            #expect(isEmpty(try await phone.connect(stranger)))
        }

        let back = try await phone.connect(phone.owner(server))
        #expect(back.drafts["scout"] == "Half a thought")
        #expect(back.drafts[outbox: "scout"].map(\.text) == ["First", "Second"])
    }

    @Test func nothingGoesByItselfAfterASignInEnded() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let model = try await phone.connect(phone.owner(server))
        write(in: model)
        model.signInEnded(on: server)

        // The same under a second launch: it isn't forgotten that the first may have gone.
        for _ in 0..<2 {
            let back = try await phone.connect(phone.owner(server))
            let held = back.drafts[outbox: "scout"]
            #expect(held.map(\.id) == ["q1", "q2"])
            #expect(held.map(\.outbox) == [.failed, .waiting])
            #expect(held.first?.failure != nil)
            #expect(!back.drafts.holdsOutbox)
            back.letGo()
        }
    }

    @Test func aRelaunchThatFindsTheSignInExpiredHoldsWhatWaited() async throws {
        let phone = Phone()
        defer { phone.clean() }
        write(in: try await phone.connect(phone.owner(server)))
        // Relaunched: the server says 401 before there's a model.
        AppModel.phoneSignInEnded(at: server, in: phone.storage)
        #expect(isEmpty(try await phone.connect(phone.owner(server, "alex"))))
        let back = try await phone.connect(phone.owner(server))
        #expect(back.drafts["scout"] == "Half a thought")
        #expect(back.drafts[outbox: "scout"].map(\.outbox) == [.failed, .waiting])
    }

    @Test func onlyA401EndsTheSignIn() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let down = try await phone.connect(phone.owner(server), status: 503)
        for _ in 0..<500 where down.linkCode == nil {
            // sleep-ok: the link asks for its ticket off the main thread
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(down.linkCode != nil)
        #expect(down.session == .signedIn(server))
        down.letGo()

        let expired = try await phone.connect(phone.owner(server), status: 401)
        write(in: expired)
        await waitUntilSignedOut(expired)
        #expect(expired.session == .signedOut)
        #expect(try await phone.connect(phone.owner(server)).drafts["scout"] == "Half a thought")
    }

    @Test func signingOutDeletesEveryAccountsWorkOnThatServerConnectedOrNot() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let sam = try await phone.connect(phone.owner(server))
        write(in: sam)
        sam.signInEnded(on: server)
        let alex = try await phone.connect(phone.owner(server, "alex"))
        write(in: alex)
        alex.letGo()
        let elsewhere = try await phone.connect(phone.owner(other))
        write(in: elsewhere)
        elsewhere.letGo()

        AppModel.forgetPhone(at: server, in: phone.storage)
        #expect(Set(phone.files) == [other.fileName])
        #expect(phone.storage.scopes(at: server).isEmpty)
        #expect(isEmpty(try await phone.connect(phone.owner(server))))
        #expect(isEmpty(try await phone.connect(phone.owner(server, "alex"))))
        #expect(try await phone.connect(phone.owner(other)).drafts["scout"] == "Half a thought")
    }

    @Test func signingOutFindsWorkFromBeforeAccountsWereListed() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let model = try await phone.connect(phone.owner(server))
        write(in: model)
        model.letGo()
        phone.storage.forgetScopes(at: server)

        AppModel.forgetPhone(at: server, in: phone.storage)
        #expect(phone.files.isEmpty)
    }

    @Test func aModelLetGoWritesNothingMore() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try await phone.connect(phone.owner(server))
        write(in: old)
        old.letGo()
        let new = try await phone.connect(phone.owner(server))
        new.drafts["scout"] = "A new thought"
        new.drafts.save()

        // Late answers to the old link and its sends.
        old.drafts["scout"] = "Stale"
        old.drafts[outbox: "scout"] = []
        old.drafts.save()
        old.saveCacheNow()
        let back = try await phone.connect(phone.owner(server))
        #expect(back.drafts["scout"] == "A new thought")
        #expect(back.drafts[outbox: "scout"].count == 2)
    }

    @Test func aConnectionThatCameTooLateBringsNothingBack() async throws {
        let phone = Phone()
        defer { phone.clean() }
        write(in: try await phone.connect(phone.owner(server)))
        let late = try await phone.connect(phone.owner(server))
        #expect(!isEmpty(late))
        AppModel.forgetPhone(at: server, in: phone.storage)
        late.abandon()
        #expect(phone.files.isEmpty)
        #expect(isEmpty(try await phone.connect(phone.owner(server))))
    }

    @Test func withoutAProviderNothingIsKeptForTheNextSignIn() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let unknown = phone.owner(server, provider: " ")
        #expect(!unknown.isConfirmed)
        let model = try await phone.connect(unknown)
        write(in: model)
        model.signInEnded(on: server)
        #expect(isEmpty(try await phone.connect(unknown)))

        write(in: try await phone.connect(unknown))
        AppModel.phoneSignInEnded(at: server, in: phone.storage)
        #expect(phone.files.isEmpty)
        await #expect(throws: GatewayError.self) { _ = try await phone.connect(phone.owner(server, " ")) }
    }

    @Test func switchingHoldsUnsentWorkOnItsOwnServer() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let model = try await phone.connect(phone.owner(server))
        write(in: model)
        model.letGo()
        AppModel.phoneSignInEnded(at: server, in: phone.storage)
        #expect(isEmpty(try await phone.connect(phone.owner(other))))
        let original = try await phone.connect(phone.owner(server))
        #expect(original.drafts["scout"] == "Half a thought")
        #expect(original.drafts[outbox: "scout"].map(\.outbox) == [.failed, .waiting])
    }

    @Test func unreadableWorkIsNeverDeletedByHoldingIt() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let owner = phone.owner(server)
        let model = try await phone.connect(owner)
        write(in: model)
        model.letGo()
        let file = phone.storage.drafts(try phone.storage.scope(for: owner)).appending(path: server.fileName)
        let intact = try Data(contentsOf: file)
        let broken = Data(intact.prefix(11))
        try broken.write(to: file)
        AppModel.phoneSignInEnded(at: server, in: phone.storage)
        let back = try await phone.connect(owner)
        #expect(isEmpty(back))
        #expect(try Data(contentsOf: file) == broken)
        try intact.write(to: file)
        back.drafts.readAgainIfUnreadable()
        #expect(back.drafts["scout"] == "Half a thought")
        #expect(back.drafts[outbox: "scout"].first?.outbox == .failed)
    }

    private func pin(for route: String = "g1") -> String {
        let pair = "https://bot.example.ts.net\nhttps://chat.example.com\n" + route
        return SHA256.hash(data: Data(pair.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    @Test func verifiedMoveCarriesWorkExactlyOnceAndHoldsEvenAfterRelaunch() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try await phone.connect(phone.owner(server))
        write(in: old)
        old.letGo()
        AppModel.phoneSignInEnded(at: server, in: phone.storage)
        phone.storage.rememberMove(from: server, to: other)
        let moved = try await phone.connect(phone.owner(other), pin: pin())
        #expect(!moved.drafts.leftOnPreviousServer)
        #expect(moved.drafts.words(for: "scout/report").text == "Follow up")
        #expect(moved.drafts["scout"] == "Half a thought")
        #expect(moved.drafts[outbox: "scout"].map(\.id) == ["q1", "q2"])
        #expect(moved.drafts[outbox: "scout"].map(\.outbox) == [.failed, .waiting])
        moved.letGo()
        #expect(isEmpty(try await phone.connect(phone.owner(server))))
        let back = try await phone.connect(phone.owner(other))
        #expect(back.drafts[outbox: "scout"].map(\.outbox) == [.failed, .waiting])
        #expect(back.drafts.words(for: "scout/report").text == "Follow up")
        back.letGo()
        AppModel.forgetPhone(at: other, in: phone.storage)
        #expect(isEmpty(try await phone.connect(phone.owner(other), pin: pin())))
    }

    @Test func matchingNamesOrAnUnverifiedAddressNeverMoveWork() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let original = try await phone.connect(phone.owner(server))
        write(in: original)
        original.letGo()
        AppModel.phoneSignInEnded(at: server, in: phone.storage)
        let elsewhere = try GatewayAddress(parsing: "https://third.example.com")
        let mismatches: [(PhoneOwner, String?)] = [
            (phone.owner(other), nil), (phone.owner(other), String(repeating: "0", count: 64)),
            (phone.owner(other, "alex"), pin()), (phone.owner(other, provider: "oauth"), pin()),
            (phone.owner(other, provider: ""), pin()), (phone.owner(other, gateway: "g2"), pin()),
            (phone.owner(other, gateway: "g2"), pin(for: "g2")), (phone.owner(elsewhere), pin()),
        ]
        for (account, approval) in mismatches {
            phone.storage.rememberMove(from: server, to: account.address)
            let new = try await phone.connect(account, pin: approval)
            #expect(isEmpty(new))
            #expect(!new.drafts.leftOnPreviousServer)
            new.letGo()
        }
        #expect(try await phone.connect(phone.owner(server)).drafts["scout"] == "Half a thought")
    }

    @Test func existingDraftAtNewAddressWinsAndBothCopiesStay() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let old = try await phone.connect(phone.owner(server))
        write(in: old)
        old.letGo()
        AppModel.phoneSignInEnded(at: server, in: phone.storage)
        let existing = try await phone.connect(phone.owner(other))
        existing.drafts["scout"] = "A newer draft"
        existing.letGo()
        phone.storage.rememberMove(from: server, to: other)
        let new = try await phone.connect(phone.owner(other), pin: pin())
        #expect(new.drafts.leftOnPreviousServer)
        #expect(new.drafts["scout"] == "A newer draft")
        #expect(new.drafts[outbox: "scout"].isEmpty)
        #expect(try await phone.connect(phone.owner(server)).drafts["scout"] == "Half a thought")
    }

    @Test func moveFromBeforeGatewayIDsRequiresTheOldAccountFile() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let owner = phone.owner(server)
        let scope = try phone.storage.scope(for: owner)
        let folder = phone.storage.drafts(scope)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let legacy = try JSONEncoder().encode(["scout": "رسالة قبل تغيير العنوان"])
        try legacy.write(to: folder.appending(path: server.fileName))
        AppModel.phoneSignInEnded(at: server, in: phone.storage)
        phone.storage.rememberMove(from: server, to: other)
        let moved = try await phone.connect(phone.owner(other), pin: pin())
        #expect(moved.drafts["scout"] == "رسالة قبل تغيير العنوان")
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: server.fileName).path))
    }

    @Test func damagedSourceDoesNotBlockSignInOrMoveIntoTheNewAccount() async throws {
        let phone = Phone()
        defer { phone.clean() }
        let owner = phone.owner(server)
        let original = try await phone.connect(owner)
        write(in: original)
        original.letGo()
        let file = phone.storage.drafts(try phone.storage.scope(for: owner)).appending(path: server.fileName)
        let data = Data("{".utf8)
        try data.write(to: file)
        AppModel.phoneSignInEnded(at: server, in: phone.storage)
        phone.storage.rememberMove(from: server, to: other)
        let moved = try await phone.connect(phone.owner(other), pin: pin())
        #expect(moved.isSignedIn)
        #expect(moved.drafts.leftOnPreviousServer)
        #expect(isEmpty(moved))
        #expect(try Data(contentsOf: file) == data)
    }
}
