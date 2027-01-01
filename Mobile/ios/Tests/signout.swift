import Foundation

private let host = "bot.example.ts.net"
private let phoneServer = try! ServerAddress("https://" + host)

private func cookie(_ name: String, _ value: String, at host: String = host) -> HTTPCookie {
    HTTPCookie(properties: [.domain: host, .path: "/", .name: name, .value: value, .secure: "TRUE"])!
}

private func held(_ storage: HTTPCookieStorage, at host: String = host) -> [String] {
    (storage.cookies(for: URL(string: "https://\(host)/")!) ?? []).map { "\($0.name)=\($0.value)" }.sorted()
}

/// Never the phone's own cookies: each storage is in memory.
private func storage(_ cookies: [HTTPCookie] = []) -> HTTPCookieStorage {
    let storage = URLSessionConfiguration.ephemeral.httpCookieStorage!
    for cookie in cookies { storage.setCookie(cookie) }
    return storage
}

private func signedIn() -> (saved: HTTPCookieStorage, signIn: PhoneSignIn) {
    let saved = storage([
        cookie("hermes_session_at", "old"), cookie("hermes_session_rt", "renew-old"), cookie("theme", "dark"),
        cookie("hermes_session_at", "elsewhere", at: "other.example.ts.net"),
    ])
    return (saved, PhoneSignIn(server: phoneServer, cookies: storage(), saved: saved))
}

private func pair() async -> PhonePairing.SignIn {
    let code = "https://\(host)/#iolite-pair=" + String(repeating: "a", count: 43)
    guard case .pairing(let code)? = ScannedCode(code) else { preconditionFailure() }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FakeServer.self]
    FakeServer.reset(FakeServer.Answer())
    return try! await PhonePairing(configuration: configuration).signIn(with: code)
}

func checkRenewals() async {
    // In use: what the server renews or removes is saved, and nothing else changes.
    var (saved, signIn) = signedIn()
    precondition(held(signIn.cookies) == held(saved), "The connection starts without the saved sign-in")
    signIn.cookies.setCookie(cookie("hermes_session_at", "renewed"))
    signIn.save()
    precondition(held(saved) == ["hermes_session_at=renewed", "hermes_session_rt=renew-old", "theme=dark"])
    signIn.cookies.deleteCookie(cookie("hermes_session_at", "renewed"))
    signIn.save()
    precondition(held(saved) == ["hermes_session_rt=renew-old", "theme=dark"])

    // Signed out: gone at once, and a late renewal doesn't bring it back.
    (saved, signIn) = signedIn()
    signIn.end(forgetting: true)
    precondition(held(saved) == ["theme=dark"])
    precondition(!signIn.isClosed && held(signIn.cookies).contains("hermes_session_at=old"))
    signIn.cookies.setCookie(cookie("hermes_session_at", "late"))
    signIn.save()
    precondition(held(saved) == ["theme=dark"], "A late renewal signed this phone in again")
    let relaunched = PhoneSignIn(server: phoneServer, cookies: storage(), saved: saved)
    precondition(held(relaunched.cookies) == ["theme=dark"], "Signed in again at the next launch")
    // The server is told about the latest one.
    precondition(signIn.close().map(\.value).sorted() == ["late", "renew-old"])
    precondition(signIn.isClosed && held(signIn.cookies) == ["theme=dark"])
    signIn.cookies.setCookie(cookie("hermes_session_at", "later"))
    signIn.save()
    precondition(held(saved) == ["theme=dark"], "A late renewal signed this phone in again")
    precondition(held(saved, at: "other.example.ts.net") == ["hermes_session_at=elsewhere"], "Signed out elsewhere")

    // A new sign-in on the same server: the old one's late renewal doesn't take its place.
    (saved, signIn) = signedIn()
    let next = await pair()
    precondition(held(saved).contains("hermes_session_at=old"), "A code changed the sign-in before it was kept")
    signIn.end(forgetting: false)
    precondition(held(saved).contains("hermes_session_at=old"), "Nothing is lost until the new one is kept")
    let old = signIn.close()
    next.keep(in: saved)
    let kept = held(saved)
    precondition(kept == ["__Host-hermes_session_at=new", "hermes_session_rt=renew", "theme=dark"])
    signIn.cookies.setCookie(cookie("hermes_session_rt", "late"))
    signIn.save()
    signIn.end(forgetting: true)
    precondition(held(saved) == kept, "The old sign-in touched the new one")
    precondition(!next.isSame(as: old) && !next.isSame(as: []))
    precondition(next.isSame(as: [cookie("hermes_session_rt", "renew")]), "Would sign the new one out")
    print("Verified renewals: saved while in use, and never after signing out or a new sign-in.")
}

func checkSignOut() async {
    typealias Answer = FakeServer.Answer
    func signOut(_ cookies: [HTTPCookie]? = nil) -> PhoneSignOut {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        return PhoneSignOut(
            server: phoneServer,
            cookies: cookies ?? [
                cookie("hermes_session_at", "old"), cookie("hermes_session_rt", "renew-old"), cookie("theme", "dark"),
            ], configuration: configuration)
    }
    func to(_ place: String?, _ status: Int = 302) -> Answer {
        Answer(status: status, headers: place.map { ["Location": $0] } ?? [:], body: "")
    }
    let answers: [(Answer, Bool)] = [
        (to("/login"), true), (to("https://\(host)/login"), true), (to("/login?next=%2F"), true), (to(nil, 401), true),
        (to("https://evil.example/login"), false), (to("//evil.example/login"), false), (to("http://\(host)/login"), false),
        (to("https://\(host).evil.example/login"), false), (to("/"), false), (to(nil), false), (to(nil, 200), false),
        (to(nil, 403), false), (to(nil, 404), false), (to(nil, 503), false), (Answer(fails: true), false),
    ]
    for (index, (answer, expected)) in answers.enumerated() {
        FakeServer.reset(answer)
        let told = await signOut().run(waits: [])
        precondition(told == expected, "Sign-out \(index) said \(told)")
        precondition(FakeServer.requests.count == 1, "Sign-out \(index) asked more than once")
        let request = FakeServer.requests[0]
        precondition(request.url?.absoluteString == "https://\(host)/auth/logout" && request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Origin") == nil && FakeServer.bodies[0].isEmpty)
        // This sign-in alone, whatever else is saved.
        let sent = (request.value(forHTTPHeaderField: "Cookie") ?? "").components(separatedBy: "; ").sorted()
        precondition(sent == ["hermes_session_at=old", "hermes_session_rt=renew-old"], "Sign-out \(index) sent others")
    }

    // A redirect is never followed.
    var away = to("https://evil.example/login")
    away.redirect = "https://evil.example/login"
    FakeServer.reset(away)
    let followed = await signOut().run(waits: [])
    precondition(!followed && FakeServer.requests.map { $0.url?.host() } == [host])

    // Offline: tries again, and can be asked again later.
    FakeServer.reset(Answer(fails: true))
    let waiting = signOut()
    let offline = await waiting.run(waits: [.zero, .zero])
    precondition(!offline && FakeServer.requests.count == 3)
    FakeServer.reset(to("/login"))
    let later = await waiting.run(waits: [])
    precondition(later)

    // Nothing to end: nothing asked.
    FakeServer.reset(to("/login"))
    let nothing = await signOut([cookie("theme", "dark")]).run()
    precondition(nothing && FakeServer.requests.isEmpty)

    // A clean-up that hangs doesn't hold the sign-out back for good.
    let hangs = Task<Void, Never> { try? await Task.sleep(for: .seconds(600)) }
    let took = await ContinuousClock().measure { await PhoneSignOut.wait(for: hangs, atMost: .milliseconds(50)) }
    hangs.cancel()
    precondition(took < .seconds(60))
    print("Verified sign-out: this sign-in alone, no redirects, and \(answers.count) answers.")
}
