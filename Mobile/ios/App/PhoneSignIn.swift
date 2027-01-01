import Foundation
import Synchronization

/// The sign-in one connection uses. Its cookies live in memory and are copied to the phone's saved
/// ones as the server renews them, until it ends. An answer that comes in after that stays in memory:
/// it can't bring a sign-in back, or take the place of a newer one.
final class PhoneSignIn: Sendable {
    private enum Stage { case live, ended, closed }

    /// For the connection's `URLSession`.
    let cookies: HTTPCookieStorage
    private let server: ServerAddress
    private let saved: HTTPCookieStorage
    private let stage = Mutex(Stage.live)

    init(server: ServerAddress, cookies: HTTPCookieStorage, saved: HTTPCookieStorage = .shared) {
        self.server = server
        self.cookies = cookies
        self.saved = saved
        for cookie in Self.cookies(of: server, in: saved) { cookies.setCookie(cookie) }
    }

    /// No more requests may use it.
    var isClosed: Bool { stage.withLock { $0 == .closed } }

    /// The sign-in without what renews it, for a request that goes beside another: it can't spend the
    /// refresh token the other one may be using. `nil` once the short-lived part has run out, which is
    /// when the other one is likely to renew it.
    func withoutRenewal() -> [HTTPCookie]? {
        let sent = Self.cookies(of: server, in: cookies).filter {
            !PhonePairing.isSignIn($0) || $0.name.hasSuffix("hermes_session_at")
        }
        guard !isClosed, sent.contains(where: { PhonePairing.isSignIn($0) && !$0.value.isEmpty }) else { return nil }
        return sent
    }

    /// Keeps what the server renewed or removed.
    func save() {
        stage.withLock { stage in
            guard stage == .live else { return }
            let now = Self.cookies(of: server, in: cookies)
            let before = Self.cookies(of: server, in: saved)
            for old in before where !now.contains(where: { Self.same($0, old) }) { saved.deleteCookie(old) }
            for new in now where !before.contains(new) { saved.setCookie(new) }
        }
    }

    /// Nothing is saved from here on. `forgetting` also takes the sign-in off this phone at once, so
    /// quitting the app before the server answers can't leave it signed in. Requests still work until
    /// `close`, for what has to be told to the server first.
    func end(forgetting: Bool) {
        stage.withLock { stage in
            guard stage == .live else { return }
            stage = .ended
            if forgetting { PhonePairing.forget(server, in: saved) }
        }
    }

    /// The last of it, for signing out on the server.
    func close() -> [HTTPCookie] {
        stage.withLock { $0 = .closed }
        let last = Self.cookies(of: server, in: cookies).filter(PhonePairing.isSignIn)
        PhonePairing.forget(server, in: cookies)
        return last
    }

    private static func same(_ one: HTTPCookie, _ other: HTTPCookie) -> Bool {
        one.name == other.name && one.domain == other.domain && one.path == other.path
    }

    private static func cookies(of server: ServerAddress, in storage: HTTPCookieStorage) -> [HTTPCookie] {
        guard let base = URL(string: server.origin + "/") else { return [] }
        return storage.cookies(for: base) ?? []
    }
}

/// Ends one sign-in on its server, and only that one: other devices, and a newer sign-in on this
/// phone, have their own. The cookies are kept in memory alone and sent to that server alone.
final class PhoneSignOut: NSObject, URLSessionTaskDelegate, Sendable {
    private let server: ServerAddress
    private let cookies: [HTTPCookie]
    private let session: URLSession

    init(server: ServerAddress, cookies: [HTTPCookie], configuration: URLSessionConfiguration = .ephemeral) {
        self.server = server
        self.cookies = cookies.filter { PhonePairing.isSignIn($0) && !$0.value.isEmpty }
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 8
        session = URLSession(configuration: configuration)
    }

    deinit { session.invalidateAndCancel() }

    /// Whether the server said the sign-in is over. Tries again after each of `waits`.
    func run(waits: [Duration] = [.seconds(1), .seconds(3)]) async -> Bool {
        guard !cookies.isEmpty else { return true }
        if await ask() { return true }
        for wait in waits {
            guard (try? await Task.sleep(for: wait)) != nil else { return false }
            if await ask() { return true }
        }
        return false
    }

    private func ask() async -> Bool {
        guard let url = URL(string: server.origin + "/auth/logout") else { return false }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        for (name, value) in HTTPCookie.requestHeaderFields(with: cookies) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        guard let (_, response) = try? await session.data(for: request, delegate: self),
            let http = response as? HTTPURLResponse
        else { return false }
        switch http.statusCode {
        case 401: return true
        case 302, 303:
            // Its own sign-in page. Anything else, such as a proxy's, says nothing about this sign-in.
            guard let place = http.value(forHTTPHeaderField: "Location"),
                let page = URL(string: place, relativeTo: url)?.absoluteURL
            else { return false }
            return server.contains(page.absoluteString) && page.path == "/login"
        default: return false
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    /// Waits for `work`, but no longer than `limit`.
    static func wait(for work: Task<Void, Never>, atMost limit: Duration) async {
        let (done, finish) = AsyncStream.makeStream(of: Void.self)
        let first = Task { await work.value; finish.finish() }
        let last = Task { try? await Task.sleep(for: limit); finish.finish() }
        for await _ in done {}
        first.cancel()
        last.cancel()
    }
}
