import Foundation
import Synchronization
import Testing

@testable import HermesKit

/// Several accounts of one app: each sign-in reaches one account, and only Hermes's list makes it a
/// success.
@MainActor
struct ConnectorSignInTests {
    /// Answers each method with what it's told to, whatever the order. `nil` leaves a call waiting.
    private final class Hermes: Sendable {
        typealias Answer = @Sendable (JSONValue) -> JSONValue
        let socket = FakeSocket()
        let accounts: Mutex<[JSONValue]>
        let answers: Mutex<[String: Answer]>

        init(_ rows: [JSONValue]) {
            accounts = Mutex(rows)
            answers = Mutex([
                "connectors.list": { _ in
                    ["result": ["available": true, "connectors": [["connector": "mail", "connected": true]]]]
                },
                "connectors.catalog": { _ in ["result": ["connectors": [["slug": "mail", "name": "Mail"]]]] },
                "connectors.connect": { _ in
                    [
                        "result": [
                            "op_id": "op",
                            "targets": [
                                [
                                    "name": "mail", "state": "initiated",
                                    "connect_url": "https://portal.example.com/mail",
                                ]
                            ],
                        ]
                    ]
                },
                "connection.respond": { _ in ["result": [:]] },
            ])
        }

        func on(_ method: String, _ answer: @escaping Answer) { answers.withLock { $0[method] = answer } }

        /// The vendor's page is done: what the account list becomes, and what Hermes says of it.
        func finish(_ rows: [JSONValue]? = nil, connectionID: String? = nil) {
            on("connectors.operation.status") { _ in
                if let rows { self.accounts.withLock { $0 = rows } }
                var row: [String: JSONValue] = ["name": "mail", "state": "connected"]
                row["connection_id"] = connectionID.map { .string($0) }
                return ["result": ["op_id": "op", "targets": [.object(row)]]]
            }
        }

        func sent(_ method: String) -> [JSONValue] {
            socket.sent.filter { $0["method"]?.stringValue == method }.map { $0["params"] ?? .null }
        }

        func serve() async {
            var next = 0
            while !Task.isCancelled {
                let sent = socket.sent
                while next < sent.count {
                    let call = sent[next]
                    next += 1
                    guard let method = call["method"]?.stringValue, let id = call["id"] else { continue }
                    let answer = answers.withLock { $0[method] }
                    var reply: JSONValue = ["result": ["accounts": .array(accounts.withLock { $0 })]]
                    if method != "connectors.accounts" || answer != nil {
                        reply = answer?(call["params"] ?? .null) ?? ["error": ["code": -32601, "message": "no"]]
                    }
                    guard case .object(var fields) = reply else { continue }
                    fields["jsonrpc"] = "2.0"
                    fields["id"] = id
                    let data = (try? JSONEncoder().encode(JSONValue.object(fields))) ?? Data()
                    socket.deliver(String(decoding: data, as: UTF8.self))
                }
                // sleep-ok: between looks at what the list asked for.
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
    }

    private nonisolated static func account(
        _ id: String, alias: String? = nil, label: String? = nil, status: String = "active", newest: Bool = false,
        disabled: Bool = false
    ) -> JSONValue {
        [
            "connection_id": .string(id), "connector": "mail", "label": .string(label ?? "\(id)@example.com"),
            "alias": alias.map { .string($0) } ?? .null, "status": .string(status), "active": .bool(newest),
            "disabled": .bool(disabled),
        ]
    }

    private func with(
        _ rows: [JSONValue], _ body: (ConnectorList, Hermes, ConnectorList.Connector) async throws -> Void
    ) async throws {
        let hermes = Hermes(rows)
        let channel = JSONRPCChannel(socket: hermes.socket, heartbeatInterval: .noProbe, probeAfter: .noProbe)
        await channel.start()
        let serving = Task.detached { await hermes.serve() }
        defer { serving.cancel() }
        let list = ConnectorList(profile: "ops", channel: { channel }, pollInterval: .milliseconds(1))
        await list.refresh()
        try await body(list, hermes, try #require(list.connectors.first))
    }

    private func mail(_ list: ConnectorList) -> ConnectorList.Connector? { list.connectors.first }

    private let sender: [String: JSONValue] = [
        "owner": ["type": "account"], "profile": "ops", "connectors": ["mail"],
    ]

    private func failure(_ list: ConnectorList) -> String? {
        guard case .failed(let message) = list.signIns.first?.state else { return nil }
        return message
    }

    // MARK: - Adding another

    @Test func anotherAccountGoesByItsOwnNameAndTheFirstStays() async throws {
        try await with([Self.account("one", newest: true)]) { list, hermes, connector in
            hermes.finish([Self.account("one"), Self.account("two", alias: "work", newest: true)])
            var opened: [URL] = []
            await list.signIn(to: .another("work"), of: connector) { opened.append($0) }
            #expect(
                hermes.sent("connectors.connect") == [.object(sender.merging(["alias": "work"]) { $1 })])
            #expect(opened.map(\.absoluteString) == ["https://portal.example.com/mail"])
            #expect(mail(list)?.accounts.map(\.id) == ["one", "two"])
            // Hermes marks only the newest as its pick; both work.
            #expect(mail(list)?.accounts.map(\.isActive) == [true, true])
            #expect(mail(list)?.accounts.map(\.isNewest) == [false, true])
            #expect(list.notice == "Added “work”." && list.messageID == "mail" && list.signIns.isEmpty)
        }
    }

    @Test func aWordFromHermesAboutTheAccountThatWorkedIsNoSuccess() async throws {
        try await with([Self.account("one")]) { list, hermes, connector in
            hermes.finish(connectionID: "one")
            await list.signIn(to: .another("work"), of: connector) { _ in }
            #expect(list.notice == nil)
            #expect(failure(list)?.contains("didn’t list a new account called “work”") == true)
            #expect(list.signIns.first?.target == .another("work"))
            #expect(mail(list)?.accountIDs == ["one"])
        }
    }

    @Test func aNameAnotherDeviceTookIsNeverSent() async throws {
        try await with([Self.account("one")]) { list, hermes, connector in
            hermes.accounts.withLock { $0.append(Self.account("two", alias: "work")) }
            await list.signIn(to: .another("work"), of: connector) { _ in }
            #expect(hermes.sent("connectors.connect").isEmpty)
            #expect(failure(list) == "Another account is already called “work”.")
        }
    }

    @Test func aHermesWithoutNamesIsNotAskedForAPlainConnect() async throws {
        try await with([Self.account("one")]) { list, hermes, connector in
            hermes.on("connectors.connect") { _ in
                ["error": ["code": 4000, "message": "bad", "data": ["reason": "INVALID_PARAMS"]]]
            }
            await list.signIn(to: .another("work"), of: connector) { _ in }
            #expect(hermes.sent("connectors.connect").count == 1)
            #expect(failure(list)?.contains("Nothing was changed") == true)
        }
    }

    @Test func theSameSignInTwiceSaysSo() async throws {
        let home = Self.account("one", alias: "home", label: "me@example.com")
        try await with([home]) { list, hermes, connector in
            hermes.finish([home, Self.account("two", alias: "work", label: "me@example.com")])
            await list.signIn(to: .another("work"), of: connector) { _ in }
            #expect(list.notice?.contains("the same Mail sign-in as “home”") == true)
        }
    }

    // MARK: - Signing in again

    @Test func signingInAgainNamesThatAccountAlone() async throws {
        try await with([Self.account("one"), Self.account("two", status: "expired")]) { list, hermes, connector in
            hermes.finish([Self.account("one"), Self.account("two")], connectionID: "two")
            await list.signIn(to: .again("two"), of: connector) { _ in }
            #expect(
                hermes.sent("connectors.connect") == [
                    .object(sender.merging(["reconnect": true, "connection_id": "two"]) { $1 })
                ])
            #expect(mail(list)?.accounts.map(\.isActive) == [true, true])
            #expect(list.notice == "Signed in to “two@example.com” again.")
        }
    }

    @Test func theAccountHermesPutInItsPlaceCounts() async throws {
        try await with([Self.account("one"), Self.account("old", alias: "work", status: "expired")]) {
            list, hermes, connector in
            hermes.finish([
                Self.account("one"), Self.account("old", disabled: true), Self.account("new", alias: "work"),
            ])
            await list.signIn(to: .again("old"), of: connector) { _ in }
            #expect(mail(list)?.accountIDs == ["one", "new"])
            #expect(list.notice == "Signed in to “work” again.")
        }
    }

    @Test func anotherAccountWorkingIsNoSuccess() async throws {
        try await with([Self.account("one"), Self.account("two", status: "expired")]) { list, hermes, connector in
            hermes.finish()
            await list.signIn(to: .again("two"), of: connector) { _ in }
            #expect(list.notice == nil && failure(list) != nil)
            #expect(list.signIns.map(\.target) == [.again("two")])
        }
    }

    @Test func connectReachesTheOnlyAccountByItsID() async throws {
        try await with([Self.account("one", status: "expired")]) { list, hermes, connector in
            hermes.finish([Self.account("one")], connectionID: "one")
            await list.connect(connector) { _ in }
            #expect(hermes.sent("connectors.connect").first?["connection_id"] == "one")
            #expect(list.connecting["mail"] == nil)
        }
    }

    @Test func stoppingOneLeavesTheOther() async throws {
        try await with([Self.account("one", status: "expired"), Self.account("two", status: "expired")]) {
            list, hermes, connector in
            let initiated: @Sendable (String) -> JSONValue = { operation in
                [
                    "result": [
                        "op_id": .string(operation),
                        "targets": [
                            ["name": "mail", "state": "initiated", "connect_url": "https://portal.example.com"]
                        ],
                    ]
                ]
            }
            hermes.on("connectors.connect") { initiated("op-\($0["connection_id"]?.stringValue ?? "")") }
            hermes.on("connectors.operation.status") { initiated($0["op_id"]?.stringValue ?? "") }
            let first = Task { await list.signIn(to: .again("one"), of: connector) { _ in } }
            try await waitUntilOnMain { list.signIns.first?.state == .waiting }
            let second = Task { await list.signIn(to: .again("two"), of: connector) { _ in } }
            try await waitUntilOnMain { list.signIns.map(\.state) == [.waiting, .waiting] }
            await list.cancel(list.signIns[0])
            #expect(list.signIns.map(\.target) == [.again("two")])
            #expect(hermes.sent("connection.respond").compactMap { $0["op_id"]?.stringValue } == ["op-one"])
            await list.cancel(list.signIns[0])
            await first.value
            await second.value
        }
    }

    // MARK: - Names

    @Test func takesOnlyNamesHermesTakes() {
        #expect(AccountAlias.suggestion("Client A_b") == "client-a-b")
        for alias in ["work", "2nd", String(repeating: "a", count: 32)] { #expect(AccountAlias.problem(alias) == nil) }
        for alias in ["", "-work", "الفريق", "a@b", String(repeating: "a", count: 33)] {
            #expect(AccountAlias.problem(alias) != nil)
        }
        // An account without a name answers to its label.
        let team = ConnectorAccount(id: "x", label: "Team", alias: nil, status: "active", isActive: true)
        #expect(AccountAlias.problem("team", others: [team])?.contains("already") == true)
    }

    @Test func aRenameToATakenNameIsRefusedHere() async throws {
        try await with([Self.account("one", alias: "home"), Self.account("two", alias: "work")]) {
            list, hermes, connector in
            #expect(await !list.rename(connector.accounts[0], of: connector, to: "work"))
            #expect(list.problem == "Another account is already called “work”.")
            #expect(hermes.sent("connectors.accounts.rename").isEmpty)
        }
    }

    @Test func aFirstSignInNeverFinishedIsNotYoursYet() {
        let accounts = ConnectorAccount.bySlug(["accounts": [Self.account("one", status: "pending")]])["mail"] ?? []
        let mail = ConnectorList.Connector(
            slug: "mail", name: "Mail", summary: nil, isConnected: false, accounts: accounts)
        #expect(mail.accounts.count == 1 && !mail.isYours && !mail.needsSignIn && mail.lapsedAccounts.isEmpty)
    }

    @Test func theDemoAddsAnAccountBesideTheOthers() async throws {
        let list = ConnectorList(profile: "demo", channel: { nil })
        list.showDemo(DemoConnections.connectors)
        let github = try #require(list.connectors.first { $0.slug == "github" })
        await list.signIn(to: .another("club"), of: github) { _ in }
        #expect(
            list.connectors.first { $0.slug == "github" }?.accounts.map(\.title) == ["personal", "work", "club"])
    }
}
