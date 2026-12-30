import Foundation
import HermesKit
import WebKit

/// No web view. Only the migration from versions 1–2 uses the previous cookie store.
final class PhoneService: NSObject, HTTPTransport, URLSessionTaskDelegate, Sendable {
    let server: ServerAddress
    let urlSession: URLSession
    private let relay: String

    enum Failure: Error {
        case signIn, offline, wrongServer, unsupported, rateLimit
    }

    init(server: ServerAddress, gatewayID: String = "") {
        self.server = server
        relay = gatewayID
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = .shared
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 25
        configuration.timeoutIntervalForResource = 150
        urlSession = URLSession(configuration: configuration)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Never forward a password or a file to a redirected host.
        completionHandler(nil)
    }

    @MainActor
    func migrate() async {
        // Import each origin once. An explicit logout or a switch back to a
        // previous host must never silently replay the old WebKit login.
        let key = "NativeLoginMigratedOrigins"
        let done = UserDefaults.standard.stringArray(forKey: key) ?? []
        guard !done.contains(server.origin),
            let base = URL(string: server.origin + "/")
        else { return }
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        guard !Task.isCancelled else { return }
        for cookie in cookies where cookie.isSecure && cookie.domain.lowercased() == base.host?.lowercased() {
            guard Self.isSignIn(cookie) else { continue }
            HTTPCookieStorage.shared.setCookie(cookie)
        }
        UserDefaults.standard.set(done + [server.origin], forKey: key)
    }

    private static func isSignIn(_ cookie: HTTPCookie) -> Bool {
        let name = cookie.name.replacingOccurrences(of: #"^__(Host|Secure)-"#, with: "", options: .regularExpression)
        return name.hasPrefix("hermes_session_") || name == "hermes_webapp_signin"
            || name.hasPrefix("hermes_webapp_signin_")
    }

    func clearSignIn() {
        UserDefaults.standard.removeObject(forKey: identityKey)
        guard let base = URL(string: server.origin + "/") else { return }
        for cookie in HTTPCookieStorage.shared.cookies(for: base) ?? []
        where cookie.domain == base.host && Self.isSignIn(cookie) {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
    }

    private func request(_ path: String, json: Data? = nil) async throws -> Data {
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
        let (data, response) = try await urlSession.data(for: request, delegate: self)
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
        struct Providers: Decodable {
            struct Provider: Decodable {
                let name: String
                let supportsPassword: Bool?

                private enum CodingKeys: String, CodingKey {
                    case name
                    case supportsPassword = "supports_password"
                }
            }
            let providers: [Provider]
        }
        let available = try await request("/api/auth/providers")
        let providers = try JSONDecoder().decode(Providers.self, from: available).providers
        guard let provider = providers.first(where: { $0.supportsPassword == true }) else {
            throw Failure.unsupported
        }
        let body = try JSONEncoder().encode(["provider": provider.name, "username": user, "password": password])
        _ = try await request("/auth/password-login", json: body)
    }

    /// Whose account the last connection was and which gateway it went through, so a launch can read
    /// its chats while the server is asked. A cookie here doesn't say whose it is, so they aren't
    /// shown until the server has.
    struct Identity: Codable, Equatable, Sendable {
        let account: String
        let provider: String
        let route: String
    }

    private var identityKey: String { "PhoneIdentity " + server.origin }

    /// The last connection's, while this server still has a sign-in here.
    func remembered() -> Identity? {
        guard let base = URL(string: server.origin + "/"),
            HTTPCookieStorage.shared.cookies(for: base)?.contains(where: Self.isSignIn) == true,
            let data = UserDefaults.standard.data(forKey: identityKey)
        else { return nil }
        return try? JSONDecoder().decode(Identity.self, from: data)
    }

    func remember(_ identity: Identity) {
        UserDefaults.standard.set(try? JSONEncoder().encode(identity), forKey: identityKey)
    }

    /// Asks the server who is signed in and which gateway is theirs.
    func identify() async throws -> Identity {
        struct Account: Decodable {
            let userID: String
            let provider: String?

            private enum CodingKeys: String, CodingKey {
                case userID = "user_id"
                case provider
            }
        }
        struct Deployment: Decodable {
            struct Route: Decodable { let id: String; let signedIn: Bool }
            let gateways: [Route]
        }
        let decoder = JSONDecoder()
        async let me = request("/api/auth/me")
        async let app = request("/api/app")
        let account = try decoder.decode(Account.self, from: await me)
        let deployment = try decoder.decode(Deployment.self, from: await app)
        let routes = deployment.gateways.filter(\.signedIn)
        guard routes.count == 1, let route = routes.first,
            route.id.range(of: "^[a-zA-Z0-9_-]{1,128}$", options: .regularExpression) != nil
        else { throw Failure.wrongServer }
        return Identity(account: account.userID, provider: account.provider ?? "", route: route.id)
    }

    /// Who the server says is signed in, and that account's chats if they were kept here.
    func verified() async throws -> (identity: Identity, kept: PhoneCache?) {
        try await PhoneLaunch.verified(
            remembered: remembered(),
            preload: { [server] known in
                guard let address = try? GatewayAddress(parsing: server.origin) else { return nil }
                return await PhoneCache.load(address: address, account: known.account, provider: known.provider)
            },
            identify: { try await self.identify() })
    }

    /// Connects as `identity`, which the server has just named.
    func open(_ identity: Identity, kept: PhoneCache?) async throws -> AppModel {
        let transport = PhoneService(server: server, gatewayID: identity.route)
        return try await AppModel.connectedPhone(
            address: GatewayAddress(parsing: server.origin), account: identity.account,
            provider: identity.provider, transport: transport, session: transport.urlSession, kept: kept)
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
        let (data, response) = try await urlSession.data(for: native, delegate: self)
        guard let result = response as? HTTPURLResponse else { throw Failure.offline }
        return (data, result)
    }
}
