import Foundation
import HermesKit
import WebKit

/// No web view. Only the migration from versions 1–2 uses the previous cookie store.
final class PhoneService: NSObject, HTTPTransport, URLSessionTaskDelegate, Sendable {
    let server: ServerAddress
    let urlSession: URLSession
    private let signIn: PhoneSignIn
    private let relay: String

    enum Failure: Error {
        case signIn, offline, wrongServer, unsupported, rateLimit
    }

    /// `saved`: where the phone keeps its sign-ins. Only the checks pass their own.
    init(
        server: ServerAddress, configuration: URLSessionConfiguration = .ephemeral, saved: HTTPCookieStorage = .shared
    ) {
        self.server = server
        relay = ""
        let cookies = configuration.httpCookieStorage ?? HTTPCookieStorage()
        configuration.httpCookieStorage = cookies
        signIn = PhoneSignIn(server: server, cookies: cookies, saved: saved)
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 150
        urlSession = URLSession(configuration: configuration)
    }

    /// The same connection, once the gateway is known: a session of its own would open another one
    /// (TCP and TLS again) before the first screen's chats could load.
    private init(_ service: PhoneService, gatewayID: String) {
        server = service.server
        relay = gatewayID
        urlSession = service.urlSession
        signIn = service.signIn
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Never forward a password or a file to a redirected host.
        completionHandler(nil)
    }

    private static let migratedKey = "NativeLoginMigratedOrigins"

    /// A code just signed this phone in: an old WebKit login mustn't take its place.
    static func skipMigration(of server: ServerAddress) {
        let done = UserDefaults.standard.stringArray(forKey: migratedKey) ?? []
        guard !done.contains(server.origin) else { return }
        UserDefaults.standard.set(done + [server.origin], forKey: migratedKey)
    }

    @MainActor
    func migrate() async {
        // Import each origin once. An explicit logout or a switch back to a
        // previous host must never silently replay the old WebKit login.
        let done = UserDefaults.standard.stringArray(forKey: Self.migratedKey) ?? []
        guard !done.contains(server.origin),
            let base = URL(string: server.origin + "/") else { return }
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        guard !Task.isCancelled else { return }
        for cookie in cookies where cookie.isSecure && cookie.domain.lowercased() == base.host?.lowercased() {
            guard PhonePairing.isSignIn(cookie) else { continue }
            signIn.cookies.setCookie(cookie)
        }
        signIn.save()
        UserDefaults.standard.set(done + [server.origin], forKey: Self.migratedKey)
    }

    var address: GatewayAddress? { try? GatewayAddress(parsing: server.origin) }

    /// Keeps what the server renewed on a socket, which no request here saw.
    func saveSignIn() { signIn.save() }

    /// Takes the sign-in off this phone, for good: nothing that comes in later brings it back.
    func forgetSignIn() {
        signIn.end(forgetting: true)
        Self.skipMigration(of: server)
    }

    /// Stops everything. The sign-in that was in use goes to `PhoneSignOut`; the saved one is left alone.
    func close() -> [HTTPCookie] {
        signIn.end(forgetting: false)
        urlSession.getAllTasks { $0.forEach { $0.cancel() } }
        return signIn.close()
    }

    private func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        // Never a sign-in problem: a model left behind would take it as an expired one, and delete
        // the drafts the new sign-in shares.
        guard !signIn.isClosed else { throw Failure.offline }
        // A cancelled request may have renewed the sign-in already.
        defer { signIn.save() }
        let answer = try await urlSession.data(for: request, delegate: self)
        guard !signIn.isClosed else { throw Failure.offline }
        return answer
    }

    /// `cookies`: sent in place of the sign-in's own, and what the answer sets isn't kept.
    private func request(_ path: String, json: Data? = nil, cookies: [HTTPCookie]? = nil) async throws -> Data {
        guard let url = URL(string: server.origin + path), server.contains(url.absoluteString) else {
            throw Failure.wrongServer
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let json {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = json
        }
        if let cookies {
            request.httpShouldHandleCookies = false
            for (name, value) in HTTPCookie.requestHeaderFields(with: cookies) {
                request.setValue(value, forHTTPHeaderField: name)
            }
        }
        let (data, response) = try await data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw Failure.offline }
        switch status {
        case 200..<300: return data
        case 401: throw Failure.signIn
        case 429: throw Failure.rateLimit
        case 403, 404: throw Failure.wrongServer
        default: throw Failure.offline
        }
    }

    func signIn(user: String, password: String) async throws {
        // No password goes to the open internet, whatever the server offers.
        guard !server.takesOnlyCodes() else { throw Failure.unsupported }
        struct Providers: Decodable {
            struct Provider: Decodable { let name: String; let supports_password: Bool? }
            let providers: [Provider]
        }
        let available = try await request("/api/auth/providers")
        let providers = try JSONDecoder().decode(Providers.self, from: available).providers
        guard let provider = providers.first(where: { $0.supports_password == true }) else {
            throw Failure.unsupported
        }
        let body = try JSONEncoder().encode(["provider": provider.name, "username": user, "password": password])
        _ = try await request("/auth/password-login", json: body)
    }

    private struct Account: Decodable { let user_id: String; let provider: String? }
    private struct Deployment: Decodable {
        struct Route: Decodable { let id: String; let signedIn: Bool }
        let gateways: [Route]
    }

    /// Who is signed in, and the deployment's gateways. Either request may renew an old sign-in.
    /// Some providers revoke reused tokens, and a proxy in front may drop what `/api/app` renewed. So
    /// only `/api/auth/me` ever carries that token while the other is out, and it alone says whether
    /// the sign-in is over.
    private func identify() async throws -> (Account, Deployment) {
        let decoder = JSONDecoder()
        guard let cookies = signIn.withoutRenewal() else {
            let account = try decoder.decode(Account.self, from: await request("/api/auth/me"))
            return (account, try decoder.decode(Deployment.self, from: await request("/api/app")))
        }
        // Cancelled with this, and as soon as the account's request fails.
        async let early = request("/api/app", cookies: cookies)
        let account = try decoder.decode(Account.self, from: await request("/api/auth/me"))
        let answer: Data
        do {
            answer = try await early
        } catch Failure.signIn {
            // It had run out after all, and has been renewed since.
            answer = try await request("/api/app")
        }
        return (account, try decoder.decode(Deployment.self, from: answer))
    }

    func connect() async throws -> AppModel {
        let (account, deployment) = try await identify()
        let routes = deployment.gateways.filter(\.signedIn)
        guard routes.count == 1, let route = routes.first,
            route.id.range(of: "^[a-zA-Z0-9_-]{1,128}$", options: .regularExpression) != nil
        else { throw Failure.wrongServer }
        let transport = PhoneService(self, gatewayID: route.id)
        return try await AppModel.connectedPhone(
            address: GatewayAddress(parsing: server.origin), account: account.user_id,
            provider: account.provider ?? "", gatewayID: route.id, transport: transport, session: transport.urlSession)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, server.contains(url.absoluteString), !relay.isEmpty else {
            throw Failure.wrongServer
        }
        let path = String(url.absoluteString.dropFirst(server.origin.count))
        var native = request
        if path != "/api/auth/ws-ticket" && path != "/api/auth/me" && path != "/api/status" {
            guard path.hasPrefix("/api/"),
                let proxied = URL(string: server.origin + "/api/gateways/" + relay + "/http" + path)
            else { throw Failure.unsupported }
            native.url = proxied
        }
        native.setValue(nil, forHTTPHeaderField: "Authorization")
        native.setValue(nil, forHTTPHeaderField: "Cookie")
        native.setValue(server.origin, forHTTPHeaderField: "Origin")
        let (data, response) = try await data(for: native)
        guard let result = response as? HTTPURLResponse else { throw Failure.offline }
        return (data, result)
    }
}
