import Foundation

/// A server that answers from here, so nothing leaves this Mac.
final class FakeServer: URLProtocol, @unchecked Sendable {
    struct Answer: Sendable {
        var status = 200
        var headers = ["Content-Type": "application/json", "Set-Cookie": FakeServer.signIn]
        var body = #"{"ok":true}"#
        var redirect: String?
        var fails = false
    }

    static let signIn =
        "__Host-hermes_session_at=new; Path=/; Secure; HttpOnly; SameSite=Lax, "
        + "hermes_session_rt=renew; Path=/; Secure; HttpOnly; Expires=Fri, 01 Jan 2100 00:00:00 GMT"

    nonisolated(unsafe) static var answer = Answer()
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var bodies: [Data] = []

    static func reset(_ next: Answer) {
        answer = next
        requests = []
        bodies = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests.append(request)
        Self.bodies.append(request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data())
        let answer = Self.answer
        guard !answer.fails, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(
            url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        if let redirect = answer.redirect {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: redirect)!), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var part = [UInt8](repeating: 0, count: 256)
        while case let count = stream.read(&part, maxLength: part.count), count > 0 { data.append(contentsOf: part[..<count]) }
        return data
    }
}

private let origin = "https://bot.example.ts.net"
/// Made up for these checks.
private let secret = "abcDEF0123456789_-abcDEF0123456789_-abcDEF0"

func checkPairingCodes() {
    precondition(secret.count == 43)
    let link = origin + "/#iolite-pair=" + secret
    guard case .pairing(let code)? = ScannedCode(link) else { preconditionFailure("A good code was refused") }
    precondition(code.server.origin == origin)
    precondition(ScannedCode(origin) == .address(code.server))

    for printed in ["\(code)", String(reflecting: code), String(describing: ScannedCode(link)!)] {
        precondition(!printed.contains(secret), "A printed code shows its secret")
    }
    var dumped = ""
    dump(ScannedCode(link)!, to: &dumped)
    precondition(!dumped.contains(secret), "A dumped code shows its secret")

    let refused = [
        origin + "#iolite-pair=" + secret, origin + "/?x=1#iolite-pair=" + secret,
        origin + "/setup#iolite-pair=" + secret, origin + ":8443/#iolite-pair=" + secret,
        origin + "/#iolite-pair=" + secret.dropLast(), link + "A", link + "=", link + "&x=1", link + "\n",
        origin + "/#iolite-pair=" + secret.dropLast() + "+", origin + "/#iolite-pair=" + secret.dropLast() + "é",
        origin + "/?iolite-pair=" + secret, origin + "/#IOLITE-PAIR=" + secret, " " + link,
        "https://BOT.example.ts.net/#iolite-pair=" + secret, "http://bot.example.ts.net/#iolite-pair=" + secret,
        "https://user@bot.example.ts.net/#iolite-pair=" + secret, "https://example.com/#iolite-pair=" + secret,
        "https://bot.example.ts.net.evil.example/#iolite-pair=" + secret, "https://ts.net/#iolite-pair=" + secret,
    ]
    for text in refused { precondition(ScannedCode(text) == nil, "Accepted a code it shouldn't: \(refused.firstIndex(of: text)!)") }
    print("Verified pairing codes, and refused \(refused.count) others.")
}

/// A build with one public name of its own, beside the tailnet ones.
func checkPublicCodes() {
    let host = "chat.example.com"
    let link = "https://\(host)/#iolite-pair=" + secret
    precondition(ServerAddress.pairHost == nil, "A build names no public server by itself")
    precondition(ScannedCode(link) == nil, "Took a public code without a name set")
    guard case .pairing(let code)? = ScannedCode(link, pairHost: host) else {
        preconditionFailure("The build's own public code was refused")
    }
    precondition(code.server.origin == "https://" + host && !code.server.isTailnet)
    precondition(code.server.takesOnlyCodes(host) && !code.server.takesOnlyCodes(nil))
    guard case .pairing(let tailnet)? = ScannedCode(origin + "/#iolite-pair=" + secret, pairHost: host) else {
        preconditionFailure("A public name took the private route away")
    }
    precondition(!tailnet.server.takesOnlyCodes(host))

    let refused = [
        // The address alone has nothing to sign in with there.
        "https://\(host)", "https://\(host)/",
        "https://other.example.com/#iolite-pair=" + secret, "https://a.\(host)/#iolite-pair=" + secret,
        "https://example.com/#iolite-pair=" + secret, "https://\(host).evil.example/#iolite-pair=" + secret,
        "https://Chat.example.com/#iolite-pair=" + secret, "https://\(host)./#iolite-pair=" + secret,
        "https://\(host):443/#iolite-pair=" + secret, "https://\(host):8443/#iolite-pair=" + secret,
        "https://\(host)/x#iolite-pair=" + secret, "https://\(host)//#iolite-pair=" + secret,
        "https://\(host)/?x=1#iolite-pair=" + secret, "https://\(host)#iolite-pair=" + secret,
        "https://me@\(host)/#iolite-pair=" + secret, "http://\(host)/#iolite-pair=" + secret,
        "\(host)/#iolite-pair=" + secret, " " + link, link + "A", link + "/", String(link.dropLast()),
    ]
    for (index, text) in refused.enumerated() {
        precondition(ScannedCode(text, pairHost: host) == nil, "Accepted a public code it shouldn't: \(index)")
    }

    for name in [host, "a.b-c.example.xn--p1ai"] { precondition(ServerAddress.pairHost(name) == name) }
    let settings = [
        nil, "", " ", "$(IOLITE_PAIR_HOST)", "https://\(host)", "\(host)/", "\(host):443", "Chat.example.com",
        "*.example.com", "example", "203.0.113.7", "1.0x7f", "[::1]", "bot.example.ts.net", "ts.net", "x.ts.net",
        "chat..example.com", "-a.example.com", "\(host).", "app.localhost", " \(host)", "\(host),b.example.com",
    ]
    for name in settings { precondition(ServerAddress.pairHost(name) == nil, "Took \(name ?? "nil") as a public name") }
    for problem in [PhonePairing.Problem.expired, .busy, .unsupported, .offline, .server] {
        let words = problem.words(onlyCodes: true)
        precondition(!words.contains("Tailscale") && !words.contains("address") && !words.contains("password"))
    }
    print("Verified the build's own public name, and refused \(refused.count) other codes and \(settings.count) names.")
}

func checkPairing(pairHost: String? = nil) async {
    let origin = pairHost.map { "https://" + $0 } ?? origin
    guard case .pairing(let code)? = ScannedCode(origin + "/#iolite-pair=" + secret, pairHost: pairHost) else {
        preconditionFailure()
    }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FakeServer.self]
    let pairing = PhonePairing(configuration: configuration)
    let base = URL(string: origin + "/")!
    // In memory, and already signed in.
    let phone = URLSessionConfiguration.ephemeral.httpCookieStorage!
    func sessions() -> [String] { (phone.cookies(for: base) ?? []).map { "\($0.name)=\($0.value)" }.sorted() }
    for name in ["hermes_session_at", "other"] {
        phone.setCookie(
            HTTPCookie(properties: [.domain: base.host()!, .path: "/", .name: name, .value: "old", .secure: "TRUE"])!)
    }
    let before = sessions()
    precondition(before.count == 2)

    typealias Answer = FakeServer.Answer
    let failures: [(Answer, PhonePairing.Problem)] = [
        (Answer(status: 401), .expired), (Answer(status: 429), .busy), (Answer(status: 404), .unsupported),
        (Answer(status: 500), .server), (Answer(status: 201), .server), (Answer(fails: true), .offline),
        (Answer(body: #"{"ok":false}"#), .server), (Answer(body: "<p>Hi</p>"), .server),
        (Answer(headers: ["Content-Type": "text/html", "Set-Cookie": FakeServer.signIn]), .server),
        (Answer(headers: ["Content-Type": "application/json"]), .server),
        (Answer(headers: ["Content-Type": "application/json", "Set-Cookie": "theme=dark; Path=/; Secure"]), .server),
        (Answer(headers: ["Content-Type": "application/json", "Set-Cookie": "hermes_session_at=x; Path=/"]), .server),
        (
            Answer(
                headers: [
                    "Content-Type": "application/json",
                    "Set-Cookie": "hermes_session_at=x; Path=/; Secure; Domain=ts.net",
                ]), .server
        ),
        (Answer(status: 307, redirect: "https://evil.example/auth/iolite/pair"), .server),
    ]
    for (index, (answer, expected)) in failures.enumerated() {
        FakeServer.reset(answer)
        do {
            _ = try await pairing.signIn(with: code)
            preconditionFailure("Pairing \(index) should have failed")
        } catch {
            precondition(error as? PhonePairing.Problem == expected, "Pairing \(index) said \(error)")
        }
        // One try, at the scanned server: a code is spent once.
        precondition(FakeServer.requests.map { $0.url?.host() } == [base.host()], "Pairing \(index) asked elsewhere")
        precondition(sessions() == before, "Pairing \(index) touched the sign-in on this phone")
    }

    FakeServer.reset(Answer())
    do {
        let signIn = try await pairing.signIn(with: code)
        let request = FakeServer.requests[0]
        precondition(request.url?.absoluteString == origin + "/auth/iolite/pair")
        precondition(request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        precondition(!(request.allHTTPHeaderFields ?? [:]).values.contains { $0.contains(secret) })
        let sent = try JSONDecoder().decode([String: String].self, from: FakeServer.bodies[0])
        precondition(sent == ["code": secret])
        precondition(sessions() == before, "Signed in before it was kept")
        signIn.keep(in: phone)
        precondition(sessions() == ["__Host-hermes_session_at=new", "hermes_session_rt=renew", "other=old"])
    } catch { preconditionFailure("A good code was refused: \(error)") }
    print("Verified pairing: one request, no redirects, and \(failures.count) failures that keep the sign-in.")
}
