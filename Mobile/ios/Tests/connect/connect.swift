import Foundation
import HermesKit
import Synchronization

/// Connecting, against a made-up server in this process: which requests go, when, and with which cookies.
/// Model a provider with single-use refresh tokens. Either endpoint may renew a session, but an
/// identity check inside a proxy can spend the token without returning new cookies to the phone.
private let host = "bot.example.ts.net"
private let server = try! ServerAddress("https://" + host)
private let me = "/api/auth/me"
private let app = "/api/app"

private final class Server: URLProtocol, @unchecked Sendable {
    struct Asked: Equatable { let path: String; let cookies: [String] }
    struct State {
        var access = "a1"
        var refresh = "r1"
        var spent: Set<String> = []
        var isOver = false
        var status: [String: Int] = [:]
        // Hold the first pair until the test has observed both starts. The third request,
        // if any, is the real retry after renewal and gets an ordinary answer.
        var holdPair = false
        var held: [String: @Sendable () -> Void] = [:]
        var gateways = #"[{"id":"work","signedIn":true}]"#
        var asked: [Asked] = []
        var stopped: [String] = []
        var out = 0
        /// How many times a request went with none already out: what the phone waits for, one after another.
        var rounds = 0
    }
    static let state = Mutex(State())
    /// Answered or stopped, whichever came first.
    private let isDone = Mutex(false)
    private func finish() -> Bool {
        isDone.withLock { done in
            defer { done = true }; return !done
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// As the system's loader does it: the jar's cookies go, and come back, unless the request says no.
    private var jar: HTTPCookieStorage? {
        request.httpShouldHandleCookies ? Self.jar : nil
    }
    /// Set between connections only.
    nonisolated(unsafe) static var jar: HTTPCookieStorage?

    override func startLoading() {
        let url = request.url!
        precondition(url.scheme == "https" && url.host() == host, "Asked another server")
        let sent: [String: String] =
            if let jar {
                Dictionary(uniqueKeysWithValues: (jar.cookies(for: url) ?? []).map { ($0.name, $0.value) })
            } else {
                Dictionary(
                    uniqueKeysWithValues: (request.value(forHTTPHeaderField: "Cookie") ?? "").split(separator: "; ").map
                    {
                        let pair = $0.split(separator: "=", maxSplits: 1).map(String.init)
                        return (pair[0], pair[1])
                    })
            }
        let respond: @Sendable () -> Void = { [self] in answer(url, sent) }
        let held = Self.state.withLock { state in
            state.asked.append(Asked(path: url.path, cookies: sent.map { "\($0)=\($1)" }.sorted()))
            if state.out == 0 { state.rounds += 1 }
            state.out += 1
            if state.holdPair, state.asked.count <= 2 {
                state.held[url.path] = respond
                return true
            }
            return false
        }
        if !held { DispatchQueue.global().async(execute: respond) }
    }

    static func take(_ path: String) -> @Sendable () -> Void {
        let respond = state.withLock { $0.held.removeValue(forKey: path) }
        guard let respond else { preconditionFailure("No request to release for \(path)") }
        return respond
    }

    static func release(_ path: String) {
        take(path)()
    }

    override func stopLoading() {
        guard finish() else { return }
        Self.state.withLock {
            $0.held[request.url!.path] = nil
            $0.out -= 1; $0.stopped.append(request.url!.path)
        }
    }

    private func answer(_ url: URL, _ sent: [String: String]) {
        guard finish() else { return }
        var headers = ["Content-Type": "application/json"]
        let (status, body) = Self.state.withLock { state -> (Int, String) in
            state.out -= 1
            if let forced = state.status[url.path] { return (forced, "{}") }
            var allowed = !state.isOver && sent["hermes_session_at"] == state.access
            if !allowed, !state.isOver, let token = sent["hermes_session_rt"] {
                if state.spent.contains(token) {
                    state.isOver = true
                } else if token == state.refresh {
                    state.spent.insert(token)
                    state.access += "+"
                    state.refresh += "+"
                    allowed = true
                    if url.path == me {
                        headers["Set-Cookie"] =
                            "hermes_session_at=\(state.access); Path=/; Secure; HttpOnly; Max-Age=900, "
                            + "hermes_session_rt=\(state.refresh); Path=/; Secure; HttpOnly; Max-Age=90000"
                    }
                }
            }
            guard allowed else {
                // Hermes clears what it refuses.
                headers["Set-Cookie"] = "hermes_session_at=; Path=/; Secure; Max-Age=0"
                return (401, "{}")
            }
            return (
                200, url.path == me ? #"{"user_id":"demo","provider":"basic"}"# : #"{"gateways":\#(state.gateways)}"#
            )
        }
        if let jar {
            jar.setCookies(
                HTTPCookie.cookies(withResponseHeaderFields: headers, for: url), for: url, mainDocumentURL: nil)
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/2", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func cookie(_ name: String, _ value: String, lasts: Double = 900, at host: String = host) -> HTTPCookie {
    HTTPCookie(properties: [
        .domain: host, .path: "/", .name: name, .value: value, .secure: "TRUE",
        .expires: Date.now.addingTimeInterval(lasts),
    ])!
}

private struct Phone {
    let saved = URLSessionConfiguration.ephemeral.httpCookieStorage!
    let service: PhoneService

    /// Never this computer's own cookies: each storage is in memory.
    init(_ cookies: [HTTPCookie], _ change: (inout Server.State) -> Void = { _ in }) {
        var state = Server.State()
        change(&state)
        let fresh = state
        Server.state.withLock { $0 = fresh }
        for cookie in cookies { saved.setCookie(cookie) }
        saved.setCookie(cookie("hermes_session_at", "elsewhere", at: "other.example.ts.net"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Server.self]
        Server.jar = configuration.httpCookieStorage
        service = PhoneService(server: server, configuration: configuration, saved: saved)
    }

    /// `nil` when it connected.
    @MainActor func connect() async -> PhoneService.Failure? {
        do {
            let model = try await service.connect()
            precondition(model.owner == "https://\(host) basic demo work", "Unexpected workspace")
            return nil
        } catch { return error as? PhoneService.Failure ?? .offline }
    }

    var kept: [String] {
        (saved.cookies(for: URL(string: server.origin + "/")!) ?? []).map { "\($0.name)=\($0.value)" }.sorted()
    }
}

private func now() -> Server.State { Server.state.withLock { $0 } }
private let access = cookie("hermes_session_at", "a1")
private let refresh = cookie("hermes_session_rt", "r1", lasts: 90_000)
private let both = ["hermes_session_at=a1", "hermes_session_rt=r1"]

@main struct Connect {
    @MainActor static func main() async {
        await usual()
        await renewals()
        await refusals()
        await cancelling()
    }

    // Cancellation can complete URLSession.data before URLProtocol.stopLoading is delivered.
    // Observe the callback itself, with a finite failure deadline, before starting the next case.
    @MainActor private static func waitFor(_ event: String, _ condition: (Server.State) -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(now()) {
            precondition(ContinuousClock.now < deadline, "Missing " + event)
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    @MainActor private static func startPair(_ phone: Phone) async -> Task<PhoneService.Failure?, Never> {
        let work = Task { await phone.connect() }
        await waitFor("concurrent requests") { $0.held.count == 2 }
        return work
    }

    @MainActor static func usual() async {
        let phone = Phone([access, refresh, cookie("theme", "dark")]) { $0.holdPair = true }
        let pair = await startPair(phone)
        Server.release(me)
        Server.release(app)
        let failure = await pair.value
        let seen = now()
        precondition(failure == nil && seen.rounds == 1 && seen.asked.count == 2, "\(seen.rounds) rounds")
        // Only the account's request carries what renews the sign-in.
        precondition(seen.asked.first { $0.path == me }?.cookies == both + ["theme=dark"])
        precondition(seen.asked.first { $0.path == app }?.cookies == ["hermes_session_at=a1", "theme=dark"])
        precondition(phone.kept == both + ["theme=dark"])

        // Whichever answers last, nothing is made before both have.
        for late in [me, app] {
            let phone = Phone([access, refresh]) { $0.holdPair = true }
            let before = AppModel.made
            let work = await startPair(phone)
            Server.release(late == me ? app : me)
            await Task.yield()
            precondition(AppModel.made == before, "Made a model before \(late) answered")
            Server.release(late)
            let failure = await work.value
            precondition(failure == nil && AppModel.made == before + 1 && now().rounds == 1)
        }
        print("Verified connecting: one round, and nothing made before both answers.")
    }

    @MainActor static func renewals() async {
        let renewed = ["hermes_session_at=a1+", "hermes_session_rt=r1+"]
        // Run out, missing or empty on this phone: one after the other, as the account's request renews it.
        for old in [[cookie("hermes_session_at", "a1", lasts: -5)], [], [cookie("hermes_session_at", "")]] {
            let phone = Phone(old + [refresh]) { $0.access = "gone" }
            let failure = await phone.connect()
            let seen = now()
            precondition(failure == nil && seen.asked.map(\.path) == [me, app] && seen.rounds == 2)
            precondition(seen.spent == ["r1"] && !seen.isOver, "A refresh token was spent twice")
            precondition(
                phone.kept == ["hermes_session_at=gone+", "hermes_session_rt=r1+"], "Lost the renewed sign-in")
        }
        // Ended on the server early, while this phone thinks it's good. Whichever arrives first, the
        // token is spent once, by the request whose answer reaches the phone.
        for late in [me, app] {
            let phone = Phone([cookie("hermes_session_at", "stale"), refresh]) { $0.holdPair = true }
            let work = await startPair(phone)
            Server.release(late == me ? app : me)
            Server.release(late)
            let failure = await work.value
            let seen = now()
            precondition(failure == nil && seen.spent == ["r1"] && !seen.isOver, "A refresh token was spent twice")
            precondition(seen.asked.count == 3 && seen.asked.last == .init(path: app, cookies: renewed))
            precondition(phone.kept == renewed, "Lost the renewed sign-in")
        }
        print("Verified renewals: each refresh token spent once, by the request that can keep the new one.")
    }

    @MainActor static func refusals() async {
        // Signed out everywhere: said as soon as the account's request says it, however slow the other is.
        let clock = ContinuousClock()
        for (status, expected) in [
            (401, PhoneService.Failure.signIn), (429, .rateLimit), (403, .wrongServer), (503, .offline),
        ] {
            let phone = Phone([access, refresh]) {
                $0.status[me] = status
                $0.holdPair = true
            }
            let work = await startPair(phone)
            Server.release(me)
            var failure: PhoneService.Failure?
            let took = await clock.measure { failure = await work.value }
            await waitFor("cancelled workspace request") { $0.out == 0 }
            precondition(failure == expected && took < .seconds(5), "\(status) said \(String(describing: failure))")
            precondition(now().stopped == [app] && now().asked.count == 2, "The other request went on")
        }
        // The gateway list's own refusals aren't asked again, and never end a sign-in by themselves.
        for (status, expected) in [
            (429, PhoneService.Failure.rateLimit), (403, .wrongServer), (404, .wrongServer), (503, .offline),
        ] {
            let phone = Phone([access, refresh]) { $0.status[app] = status }
            let failure = await phone.connect()
            precondition(failure == expected && now().asked.count == 2, "\(status) said \(String(describing: failure))")
            precondition(phone.kept == both)
        }
        // Both refuse: what the account's says counts.
        let bothRefused = Phone([access, refresh]) {
            $0.holdPair = true
            $0.status = [me: 429, app: 401]
        }
        let limitedPair = await startPair(bothRefused)
        Server.release(app)
        Server.release(me)
        let limited = await limitedPair.value
        precondition(limited == .rateLimit)
        // Still refused once the account is known, and with everything it has.
        let refused = Phone([access, refresh]) { $0.status[app] = 401 }
        let ended = await refused.connect()
        precondition(ended == .signIn && now().asked.map(\.path).sorted() == [app, app, me] && now().spent.isEmpty)
        for gateways in [
            "[]", #"[{"id":"work","signedIn":false}]"#, #"[{"id":"../x","signedIn":true}]"#,
            #"[{"id":"work","signedIn":true},{"id":"other","signedIn":true}]"#,
        ] {
            let failure = await Phone([access, refresh]) { $0.gateways = gateways }.connect()
            precondition(failure == .wrongServer, "Connected to \(gateways)")
        }
        print("Verified refusals: 401, 429 and the rest mean what they did, and stop the other request.")
    }

    @MainActor static func cancelling() async {
        let before = AppModel.made
        let phone = Phone([access, refresh]) { $0.holdPair = true }
        let work = await startPair(phone)
        work.cancel()
        _ = await work.value
        await waitFor("both cancellation callbacks") { $0.out == 0 }
        precondition(now().stopped.sorted() == [app, me] && now().out == 0 && AppModel.made == before)

        // Closed meanwhile, for another server: neither answer connects it, and the saved sign-in stays.
        let leaving = Phone([access, refresh]) { $0.holdPair = true }
        let late = await startPair(leaving)
        // The server has prepared both replies. Closing cancels outstanding requests too.
        // A reply delivered after stopLoading must do nothing.
        let account = Server.take(me)
        let workspace = Server.take(app)
        _ = leaving.service.close()
        account()
        workspace()
        let failure = await late.value
        await waitFor("closed connection") { $0.out == 0 }
        precondition(failure == .offline && leaving.kept == both && AppModel.made == before)
        print("Verified cancelling: both requests stop, and a late answer connects nobody.")
    }
}
