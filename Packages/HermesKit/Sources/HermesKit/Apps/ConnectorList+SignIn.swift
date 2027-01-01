import Foundation

/// Signing in to an app, one account at a time. Hermes takes a new `alias` as another account and a
/// `connection_id` as one to sign in to again; without either it means the app's first account, and
/// answers "connected" when that one already works.
extension ConnectorList {
    public enum SignInTarget: Hashable, Sendable {
        case first
        /// One more account, under this name.
        case another(String)
        case again(ConnectorAccount.ID)

        fileprivate var isAnother: Bool {
            if case .another = self { return true }
            return false
        }
    }

    /// One press of a sign-in button.
    public struct SignIn: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let app: Connector.ID
        public let target: SignInTarget
        public internal(set) var state = Connecting.starting
        /// Hermes's operation for it.
        var operation: String?

        public var isUnderWay: Bool {
            if case .failed = state { return false }
            return true
        }
    }

    /// What a sign-in under way needs besides its state.
    private struct Attempt {
        let id: SignIn.ID
        let connector: Connector
        let target: SignInTarget
        /// The app's accounts before it started: one that already worked proves nothing.
        var before: [ConnectorAccount]
        var operation = ""
        /// The account Hermes last said it's for. An operation is often gone by the time it has finished.
        var connectionID: String?
        let open: @MainActor (URL) -> Void
    }

    /// Why a sign-in was given up before Hermes was asked.
    private struct Refused: Error { let message: String }

    public func signIns(of connector: Connector) -> [SignIn] { signIns.filter { $0.app == connector.id } }

    /// How each app is doing in a word: a sign-in under way, or else the last that failed.
    public var connecting: [Connector.ID: Connecting] {
        signIns.reduce(into: [:]) { states, signIn in
            let shown = states[signIn.app]
            if case .failed = shown {} else if shown != nil, !signIn.isUnderWay { return }
            states[signIn.app] = signIn.state
        }
    }

    /// Signs in to a new app, or again to its only account. With several, `signIn` takes one of them.
    public func connect(_ connector: Connector, open: @escaping @MainActor (URL) -> Void) async {
        guard connector.accounts.count <= 1 else { return }
        await signIn(to: connector.accounts.first.map { .again($0.id) } ?? .first, of: connector, open: open)
    }

    /// Starts a sign-in, opens the vendor's page with `open`, and waits until Hermes says it's done,
    /// the attempt fails or six minutes pass.
    public func signIn(
        to target: SignInTarget, of connector: Connector, open: @escaping @MainActor (URL) -> Void
    ) async {
        guard let id = begin(target, of: connector) else { return }
        var attempt = Attempt(
            id: id, connector: connector, target: target, before: connector.accounts, open: open)
        if isDemo {
            update(id) { $0.state = .waiting }
            try? await Task.sleep(for: .seconds(2))
            if isUnderWay(id) { finishDemo(attempt) }
            return
        }
        guard let channel = channel() else {
            fail(id, String(localized: "Reconnect to Hermes and try again."))
            return
        }
        do {
            if target != .first { attempt.before = try await accounts(before: attempt, channel) }
            guard isUnderWay(id) else { return }
            let started = try await channel.callKeepingReason(
                "connectors.connect", params: params(for: target, of: connector), timeout: .seconds(45))
            guard let operation = started["op_id"]?.stringValue else { throw GatewayError.invalidResponse }
            // Stopped while Hermes was still answering: it's skipped there too.
            guard isUnderWay(id) else {
                await skip(connector.slug, operation: operation)
                return
            }
            attempt.operation = operation
            update(id) { $0.operation = operation }
            if try await settle(&attempt, started) { return }
            await wait(for: attempt)
        } catch let refused as Refused {
            fail(id, refused.message)
        } catch {
            fail(id, target == .first ? ConnectorErrors.describe(error) : ConnectorErrors.describeAccount(error))
        }
    }

    private func params(for target: SignInTarget, of connector: Connector) -> JSONValue {
        var params: [String: JSONValue] = [
            "owner": owner, "profile": .string(profile), "connectors": [.string(connector.slug)],
        ]
        switch target {
        case .first: break
        case .another(let alias): params["alias"] = .string(alias)
        case .again(let account):
            // An alias beside the ID is refused, and `reconnect` alone looks at every account.
            params["reconnect"] = true
            params["connection_id"] = .string(account)
        }
        return .object(params)
    }

    /// `nil` when that account's sign-in, or another new account's, is already under way.
    private func begin(_ target: SignInTarget, of connector: Connector) -> SignIn.ID? {
        let same = signIns(of: connector).filter {
            $0.target == target || ($0.target.isAnother && target.isAnother)
        }
        guard !same.contains(where: \.isUnderWay) else { return nil }
        signIns.removeAll { old in same.contains { $0.id == old.id } }
        clearMessages()
        let signIn = SignIn(app: connector.id, target: target)
        signIns.append(signIn)
        return signIn.id
    }

    private func isUnderWay(_ id: SignIn.ID) -> Bool { signIns.contains { $0.id == id && $0.isUnderWay } }

    private func update(_ id: SignIn.ID, _ change: (inout SignIn) -> Void) {
        if let index = signIns.firstIndex(where: { $0.id == id }) { change(&signIns[index]) }
    }

    private func end(_ id: SignIn.ID) { signIns.removeAll { $0.id == id } }

    private func fail(_ id: SignIn.ID, _ message: String) {
        update(id) {
            $0.state = .failed(message)
            $0.operation = nil
        }
    }

    /// The accounts as they are now. A name another device just used would sign in to that account.
    private func accounts(before attempt: Attempt, _ channel: JSONRPCChannel) async throws -> [ConnectorAccount] {
        let accounts = try await readAccounts(of: attempt.connector, channel)
        switch attempt.target {
        case .first: break
        case .another(let alias):
            if let problem = AccountAlias.problem(alias, others: accounts) { throw Refused(message: problem) }
        case .again(let id):
            guard accounts.contains(where: { $0.id == id }) else {
                throw Refused(
                    message: String(localized: "Hermes no longer has that account. Refresh the accounts."))
            }
        }
        return accounts
    }

    private func readAccounts(of connector: Connector, _ channel: JSONRPCChannel) async throws -> [ConnectorAccount] {
        let answer = try await channel.call("connectors.accounts", params: ["profile": .string(profile)])
        guard case .array = answer["accounts"] else { throw GatewayError.invalidResponse }
        return ConnectorAccount.bySlug(answer)[connector.slug] ?? []
    }

    /// Reads the app's row in an operation snapshot. Returns whether the sign-in is over; opens the
    /// page the first time one comes.
    private func settle(_ attempt: inout Attempt, _ snapshot: JSONValue) async throws -> Bool {
        guard case .array(let rows) = snapshot["targets"],
            let row = rows.compactMap(ConnectionRequest.Target.init).first(where: {
                $0.name.lowercased() == attempt.connector.slug
            })
        else { throw GatewayError.invalidResponse }
        // An answer about another account says nothing about this one.
        if case .another(let alias) = attempt.target, let named = row.alias, named != alias {
            throw GatewayError.invalidResponse
        }
        attempt.connectionID = row.connectionID ?? attempt.connectionID
        switch row.state {
        case .connected:
            if attempt.target == .first { finishFirst(attempt) } else { await confirm(attempt, connected: true) }
            return true
        case .skipped: end(attempt.id)
        case .expired, .notConnected: fail(attempt.id, Self.notInTime)
        case .failed:
            fail(attempt.id, row.detail ?? String(localized: "The sign-in didn't finish. Try again."))
        case .pending, .initiated:
            if snapshot["settled"]?.boolValue == true {
                fail(attempt.id, Self.notInTime)
                return true
            }
            if let url = row.connectURL, signIns.first(where: { $0.id == attempt.id })?.state == .starting {
                update(attempt.id) { $0.state = .waiting }
                attempt.open(url)
            }
            return false
        }
        return true
    }

    private static var notInTime: String {
        String(localized: "The sign-in wasn't finished in time. Try again.")
    }

    /// Asks over whichever link is up: signing in on a phone often takes the app away, and the
    /// socket with it.
    private func wait(for started: Attempt) async {
        var attempt = started
        let params: JSONValue = [
            "owner": owner, "profile": .string(profile), "op_id": .string(attempt.operation),
        ]
        let deadline = ContinuousClock.now + .seconds(6 * 60)
        var first = true
        while isUnderWay(attempt.id), ContinuousClock.now < deadline {
            if !first { try? await Task.sleep(for: pollInterval) }
            first = false
            guard isUnderWay(attempt.id) else { return }
            guard let channel = channel() else { continue }
            do {
                let snapshot = try await channel.call("connectors.operation.status", params: params)
                guard isUnderWay(attempt.id) else { return }
                if try await settle(&attempt, snapshot) { return }
            } catch GatewayError.rpc(code: 4004, _) {
                // Hermes let go of it; the list says how it ended.
                guard attempt.target == .first else { return await confirm(attempt, connected: false) }
                end(attempt.id)
                await reload()
                return
            } catch {
                continue
            }
        }
        if isUnderWay(attempt.id) { fail(attempt.id, Self.notInTime) }
    }

    /// Hermes can say "connected" for another account that already worked, so its list has to show
    /// this one. `connected`: it did say so, and didn't only let go of the operation.
    private func confirm(_ attempt: Attempt, connected: Bool) async {
        update(attempt.id) { $0.state = .checking }
        for look in 0..<4 {
            if look > 0 { try? await Task.sleep(for: pollInterval) }
            guard isUnderWay(attempt.id) else { return }
            guard let channel = channel(), let accounts = try? await readAccounts(of: attempt.connector, channel)
            else { continue }
            guard isUnderWay(attempt.id) else { return }
            guard
                let account = Self.signedIn(
                    attempt.target, in: accounts, before: attempt.before,
                    connectionID: attempt.connectionID, connected: connected)
            else { continue }
            end(attempt.id)
            show(accounts, of: attempt.connector)
            announce(account, among: accounts, attempt)
            Task { await reload() }
            return
        }
        if case .another(let alias) = attempt.target {
            fail(
                attempt.id,
                String(
                    localized:
                        "Hermes didn’t list a new account called “\(alias)”. It may not take another account for \(attempt.connector.name)."
                ))
        } else {
            fail(
                attempt.id,
                String(
                    localized:
                        "Hermes doesn’t show this account as signed in yet. Refresh the accounts, then try again."))
        }
        Task { await reload() }
    }

    /// The account a finished sign-in left, going by what Hermes lists now. `connectionID` is the
    /// account Hermes last said the sign-in is for, and `connected` whether it also said that one
    /// finished.
    static func signedIn(
        _ target: SignInTarget, in accounts: [ConnectorAccount], before: [ConnectorAccount], connectionID: String?,
        connected: Bool
    ) -> ConnectorAccount? {
        let working = accounts.filter(\.isActive)
        func isNew(_ account: ConnectorAccount) -> Bool { !before.contains { $0.id == account.id } }
        // One under the right name is still another sign-in's when Hermes named a different account.
        func fits(_ account: ConnectorAccount) -> Bool { connectionID == nil || account.id == connectionID }
        switch target {
        case .first: return working.first
        case .another(let alias): return working.first { $0.alias == alias && isNew($0) && fits($0) }
        case .again(let id):
            guard let old = before.first(where: { $0.id == id }) else { return nil }
            return working.first { account in
                guard fits(account) else { return false }
                if account.id == id { return !old.isActive || (connected && connectionID == id) }
                // One in its place keeps its name. Without a name, only Hermes's word tells it from
                // any other new account.
                return isNew(account) && account.alias == old.alias && (old.alias != nil || connectionID != nil)
            }
        }
    }

    private func show(_ accounts: [ConnectorAccount], of connector: Connector) {
        guard let index = connectors.firstIndex(where: { $0.id == connector.id }) else { return }
        connectors[index].accounts = accounts
        connectors[index].isConnected = accounts.contains(where: \.isActive)
        connectors[index].statusReason = nil
        // Signing in can change which tools it has.
        catalogs[connector.id] = nil
        catalogReads[connector.id] = nil
    }

    private func announce(_ account: ConnectorAccount, among accounts: [ConnectorAccount], _ attempt: Attempt) {
        let app = attempt.connector.name
        let name = account.title ?? app
        messageID = attempt.connector.id
        switch attempt.target {
        case .first: notice = String(localized: "Connected \(app).")
        case .again: notice = String(localized: "Signed in to “\(name)” again.")
        case .another:
            let added = String(localized: "Added “\(name)”.")
            // The vendor's page signs in whoever the browser already is, so the same person twice is
            // an easy slip.
            let twin = accounts.first { $0.id != account.id && $0.label != nil && $0.label == account.label }
            guard let twin, account.label != app, let other = twin.title else {
                notice = added
                return
            }
            notice =
                added + " "
                + String(
                    localized:
                        "It has the same \(app) sign-in as “\(other)”. If that’s not what you wanted, change its sign-in."
                )
        }
    }

    private func finishFirst(_ attempt: Attempt) {
        end(attempt.id)
        if let index = connectors.firstIndex(where: { $0.id == attempt.connector.id }) {
            connectors[index].isConnected = true
            connectors[index].statusReason = nil
        }
        messageID = attempt.connector.id
        notice = String(localized: "Connected \(attempt.connector.name).")
        catalogs[attempt.connector.id] = nil
        catalogReads[attempt.connector.id] = nil
        Task { await reload() }
    }

    private func finishDemo(_ attempt: Attempt) {
        #if DEBUG
            var accounts = connectors.first { $0.id == attempt.connector.id }?.accounts ?? []
            for index in accounts.indices { accounts[index].isNewest = false }
            var account = ConnectorAccount.demo(attempt.connector.slug)
            switch attempt.target {
            case .first: break
            case .another(let alias): account = .demo("\(attempt.connector.slug)-\(alias)", alias: alias)
            case .again(let id):
                guard let index = accounts.firstIndex(where: { $0.id == id }) else { return end(attempt.id) }
                let old = accounts.remove(at: index)
                account = ConnectorAccount(
                    id: id, label: old.label, alias: old.alias, status: "active", isActive: true, isNewest: true)
            }
            accounts.append(account)
            end(attempt.id)
            show(accounts, of: attempt.connector)
            announce(account, among: accounts, attempt)
        #endif
    }

    // MARK: - Stopping

    /// Stops the app's sign-ins that are under way, here and on the gateway.
    public func cancelConnecting(_ connector: Connector) async {
        for signIn in signIns(of: connector) where signIn.isUnderWay { await cancel(signIn) }
    }

    /// Stops one sign-in here and on the gateway, or clears a failed one. Other accounts' go on.
    public func cancel(_ signIn: SignIn) async {
        // The newest it is now: the operation may have come since the button was drawn.
        let operation = signIns.first { $0.id == signIn.id }?.operation
        end(signIn.id)
        if let operation { await skip(signIn.app, operation: operation) }
    }

    private func skip(_ slug: String, operation: String) async {
        let answer: JSONValue = ["targets": [["name": .string(slug), "status": "skipped"]]]
        _ = try? await channel()?.call(
            "connection.respond",
            params: ["owner": owner, "profile": .string(profile), "op_id": .string(operation), "result": answer])
    }
}
