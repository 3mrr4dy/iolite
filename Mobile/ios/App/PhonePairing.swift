import Foundation

/// What a scanned code holds: the server's address alone (codes made before pairing), or the
/// address with a single-use code that signs this phone in.
enum ScannedCode: Equatable {
    case address(ServerAddress)
    case pairing(PairingCode)

    /// Unpinned builds can propose a public server. SetupController must display
    /// this origin and obtain confirmation before redeeming its one-use code.
    static func forScan(_ text: String, pairHost: String? = ServerAddress.pairHost) -> Self? {
        if let known = Self(text, pairHost: pairHost) { return known }
        guard pairHost == nil, text.utf8.count <= 400, text.hasPrefix("https://"),
            let end = text.range(of: "/#iolite-pair=")?.lowerBound,
            let host = ServerAddress.pairHost(String(text[..<end].dropFirst(8))),
            !host.hasSuffix(".local"), !host.hasSuffix(".internal")
        else { return nil }
        return Self(text, pairHost: host)
    }

    /// `nil` for anything else a camera can read.
    init?(_ text: String, pairHost: String? = ServerAddress.pairHost) {
        if let address = ServerAddress.scanned(text) {
            self = .address(address)
        } else if let code = PairingCode(text, pairHost: pairHost) {
            self = .pairing(code)
        } else {
            return nil
        }
    }
}

/// `https://<host>.<tailnet>.ts.net/#iolite-pair=<43 characters>`, or the same with this build's own
/// public name (`ServerAddress.pairHost`) and no other. The secret is split off here and
/// goes only into the body of the one request that spends it: never an address, a preference, the
/// clipboard, a log or the screen. Printing or dumping a code shows neither it nor its length.
struct PairingCode: Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let server: ServerAddress
    fileprivate let secret: String

    private static let marker = "/#iolite-pair="

    init?(_ text: String, pairHost: String? = ServerAddress.pairHost) {
        guard text.utf8.count <= 400, let marker = text.range(of: Self.marker, options: .literal),
            let server = Self.server(String(text[..<marker.lowerBound]), pairHost)
        else { return nil }
        let secret = text[marker.upperBound...]
        guard secret.utf8.count == 43, secret.utf8.allSatisfy(Self.isCodeByte) else { return nil }
        self.server = server
        self.secret = String(secret)
    }

    private static func server(_ origin: String, _ pairHost: String?) -> ServerAddress? {
        if let server = ServerAddress.scanned(origin) { return server }
        guard let server = try? ServerAddress(origin), server.origin == origin, server.takesOnlyCodes(pairHost)
        else { return nil }
        return server
    }

    private static func isCodeByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 48...57, 65...90, 97...122, 45, 95: true
        default: false
        }
    }

    var description: String { "pairing code" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}

/// Spends a scanned code. It has its own connection with no cookies, so a refused code can't touch
/// the sign-in already on this phone: the new one is kept only once the server says yes (`keep`).
final class PhonePairing: NSObject, URLSessionTaskDelegate, Sendable {
    enum Problem: Error {
        case expired, busy, unsupported, offline, server

        /// `onlyCodes`: the server is on the open internet and takes nothing else.
        func words(onlyCodes: Bool) -> String {
            switch self {
            case .expired: "This code expired or was already used. Make a new one and scan it."
            case .busy: "Too many tries. Wait a minute, then scan a new code."
            case .unsupported where onlyCodes:
                "This server can’t sign you in with a code yet. Update iolite there, then scan a new code."
            case .offline where onlyCodes:
                "Can’t reach your server. Check your internet connection, then scan again."
            case .unsupported: "This server can’t sign you in with a code yet. Enter its address instead."
            case .offline: "Can’t reach your server. Check Tailscale and your connection, then scan again."
            case .server: "Your server couldn’t sign you in. Make a new code and scan it."
            }
        }
    }

    /// A sign-in the server gave, not on this phone until `keep`.
    struct SignIn {
        let server: ServerAddress
        fileprivate let cookies: [HTTPCookie]

        /// In place of the sign-in this phone had for the same server.
        func keep(in storage: HTTPCookieStorage = .shared) {
            PhonePairing.forget(server, in: storage)
            for cookie in cookies { storage.setCookie(cookie) }
        }

        /// Whether `old` is this same sign-in, so that ending it would end this one.
        func isSame(as old: [HTTPCookie]) -> Bool {
            cookies.contains { new in
                (new.name.hasSuffix("_at") || new.name.hasSuffix("_rt")) && !new.value.isEmpty
                    && old.contains { $0.value == new.value }
            }
        }
    }

    private let session: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        // Offline is said at once, with the code still unspent.
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        session = URLSession(configuration: configuration)
    }

    deinit { session.invalidateAndCancel() }

    func signIn(with code: PairingCode) async throws -> SignIn {
        guard let url = URL(string: code.server.origin + "/auth/iolite/pair"),
            let body = try? JSONEncoder().encode(["code": code.secret])
        else { throw Problem.server }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: self)
        } catch {
            // The system's error names the address it was reading; only its kind goes on.
            try Task.checkCancellation()
            throw Problem.offline
        }
        guard let http = response as? HTTPURLResponse else { throw Problem.server }
        switch http.statusCode {
        case 200: break
        case 401: throw Problem.expired
        case 429: throw Problem.busy
        case 404, 405: throw Problem.unsupported
        default: throw Problem.server
        }
        struct Answer: Decodable { let ok: Bool }
        guard http.mimeType?.lowercased() == "application/json",
            (try? JSONDecoder().decode(Answer.self, from: data))?.ok == true
        else { throw Problem.server }
        let cookies = Self.cookies(of: http, from: url)
        guard cookies.contains(where: { Self.isSignIn($0) && !$0.value.isEmpty }) else { throw Problem.server }
        return SignIn(server: code.server, cookies: cookies)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // The code is for the scanned server alone.
        completionHandler(nil)
    }

    /// Those for this host alone, over https alone.
    private static func cookies(of response: HTTPURLResponse, from url: URL) -> [HTTPCookie] {
        guard let header = response.value(forHTTPHeaderField: "Set-Cookie") else { return [] }
        return HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url).filter {
            $0.isSecure && $0.domain.lowercased() == url.host()
        }
    }

    /// One of the cookies Hermes signs a browser in with, or the web client's own.
    static func isSignIn(_ cookie: HTTPCookie) -> Bool {
        let name = cookie.name.replacingOccurrences(
            of: #"^__(Host|Secure)-"#, with: "", options: .regularExpression)
        return name.hasPrefix("hermes_session_") || name == "hermes_webapp_signin"
            || name.hasPrefix("hermes_webapp_signin_")
    }

    static func forget(_ server: ServerAddress, in storage: HTTPCookieStorage = .shared) {
        guard let base = URL(string: server.origin + "/") else { return }
        for cookie in storage.cookies(for: base) ?? [] where cookie.domain == base.host() && isSignIn(cookie) {
            storage.deleteCookie(cookie)
        }
    }
}
