import AppKit
import WebKit

/// Only the paired, signed-in Mac can collect a request. No web page gets a
/// handler that can launch a program. Work on Hermes's own host is independent.
@MainActor
final class MacWorkBridge: NSObject {
    private struct Pair: Decodable {
        let gateway: String
        let token: String
    }

    private static let preference = "AllowMacActionRequests"
    private let pair: Pair
    private weak var window: NSWindow?
    private weak var web: WKWebView?
    private let reviewer: MacTasks
    var commandChanged: ((String?) -> Void)? {
        didSet { reviewer.commandChanged = commandChanged }
    }
    func stopCommand(_ token: String) { reviewer.stopCommand(token) }
    var policy: MacPolicy { reviewer.policy }
    private var polling: Task<Void, Never>?
    private var observingRoute: NSKeyValueObservation?
    private var ready = false
    var enabled: Bool { UserDefaults.standard.object(forKey: Self.preference) as? Bool ?? true }
    private var live: Bool {
        guard enabled, ready, let window, web?.url.map(DesktopOrigin.route) == true else { return false }
        return window.isMiniaturized ? policy.background : window.isVisible
    }

    init?(window: NSWindow, web: WKWebView) {
        guard web.configuration.websiteDataStore.isPersistent,
            let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let file = root.appendingPathComponent("UsualBot/paired-mac.json")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
            attrs[.type] as? FileAttributeType == .typeRegular,
            (attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600,
            let data = try? Data(contentsOf: file),
            let p = try? JSONDecoder().decode(Pair.self, from: data),
            p.token.range(of: "^[a-zA-Z0-9_-]{43}$", options: .regularExpression) != nil,
            p.gateway.range(of: "^[a-zA-Z0-9_-]{1,128}$", options: .regularExpression) != nil
        else { return nil }
        self.window = window
        self.web = web
        self.pair = p
        self.reviewer = MacTasks(
            window: window, policy: MacPolicy(pair: p.gateway + "/" + p.token, defaults: .standard))
        let drafts = WindowDraft(web)
        self.reviewer.draftAction = { try await drafts.handle($0) }
        super.init()
        reviewer.stillRequested = { [weak self] id in
            guard let self, self.live else { return false }
            let reply = try? await self.send("active", fields: ["id":id])
            return reply?["active"] as? Bool == true
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(stop), name: NSWindow.willCloseNotification, object: window)
        center.addObserver(self, selector: #selector(minimize), name: NSWindow.willMiniaturizeNotification, object: window)
        for signal in [NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification] {
            center.addObserver(self, selector: #selector(start), name: signal, object: window)
        }
        observingRoute = web.observe(\.url, options: [.old, .new]) { [weak self] _, change in
            if change.oldValue != change.newValue {
                Task { @MainActor in self?.reviewer.cancel() }
            }
        }
    }

    func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        UserDefaults.standard.set(value, forKey: Self.preference)
        if value { start() } else { stop() }
    }

    func setReady(_ value: Bool) {
        ready = value
        if value { start() } else { stop() }
    }

    @objc private func start() {
        guard live, polling == nil else { return }
        polling = Task { [weak self] in
            var retrySeconds = 1
            while !Task.isCancelled, let self {
                guard self.live else { self.polling = nil; return }
                do {
                    let payload = try await self.send("poll")
                    retrySeconds = 1
                    try Task.checkCancellation()
                    guard self.live else { self.polling = nil; return }
                    if let request = payload["request"] as? [String: Any],
                        let id = request["id"] as? String
                    {
                        let route = self.web?.url
                        let operation = (request["arguments"] as? [String])?.first
                        let watch = self.watch(id, sequence: operation == "press_sequence" || operation == "activate"
                            || (operation.map(WindowInput.operations.contains) ?? false))
                        defer { watch.cancel() }
                        let result: [String: Any] = await withCheckedContinuation { continuation in
                            self.reviewer.review(request) { continuation.resume(returning: $0) }
                        }
                        try Task.checkCancellation()
                        guard self.live else { continue }
                        guard self.web?.url == route else {
                            _ = try? await self.send(
                                "answer", fields: ["id": id, "result": ["ok": false, "error": "cancelled"]])
                            continue
                        }
                        let delivery: MacResultDelivery.Payload
                        let snapshot = request["action"] as? String == MacTaskAction.macWindow.rawValue
                            && (request["arguments"] as? [String])?.first == "screenshot"
                        if snapshot || request["action"] as? String == MacTaskAction.shareImage.rawValue,
                            result["ok"] as? Bool == true, let image = result["output"] as? String
                        {
                            delivery = .image(image)
                        } else {
                            delivery = .answer(result)
                        }
                        let deadline = (request["expiresAt"] as? NSNumber).map {
                            Date(timeIntervalSince1970: $0.doubleValue)
                        } ?? Date().addingTimeInterval(15)
                        let outcome = await MacResultDelivery.deliver(
                            delivery, id: id, expires: deadline,
                            current: { self.live && self.web?.url == route },
                            send: { try await self.send($0, fields: $1) })
                        if outcome == .unconfirmed, result["ok"] as? Bool == true,
                            !Task.isCancelled, self.live, self.web?.url == route {
                            self.undelivered()
                        }
                    } else {
                        // Only empty polls need a backoff. A second command may already be queued.
                        try await Task.sleep(for: .milliseconds(450))
                    }
                } catch {
                    if Task.isCancelled { return }
                    // A single transient failure should not mark the Mac offline for ten
                    // seconds. The poll never re-executes a leased command.
                    try? await Task.sleep(for: .seconds(retrySeconds))
                    retrySeconds = min(10, retrySeconds * 2)
                }
            }
        }
    }

    /// While a command is reviewed or running, tell the server this Mac is still here, and
    /// end the command if Hermes no longer waits for it. A failed check changes nothing:
    /// the time limits on this Mac still apply.
    private func watch(_ id: String, sequence: Bool) -> Task<Void, Never> {
        Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .milliseconds(sequence ? 300 : 5000)) } catch { return }
                guard let self else { return }
                guard self.reviewer.activeCommand == id else { continue }
                guard let reply = try? await self.send("active", fields: ["id": id]), !Task.isCancelled else {
                    continue
                }
                if reply["active"] as? Bool == false, self.reviewer.activeCommand == id { self.reviewer.cancel() }
            }
        }
    }

    @objc private func minimize() {
        if !policy.background { stop() }
    }

    @objc private func stop() {
        guard let active = polling else { return }
        polling = nil
        active.cancel()
        reviewer.cancel()
        Task { [weak self] in
            guard let self, self.polling == nil else { return }
            _ = try? await self.send("offline")
        }
    }

    /// Fetch through the app's authenticated loopback connection in an isolated
    /// content world. The pairing secret stays out of the DOM and URL.
    private func send(_ operation: String, fields: [String: Any] = [:]) async throws -> [String: Any] {
        guard let web, let url = web.url, DesktopOrigin.route(url) else { throw URLError(.notConnectedToInternet) }
        var body = fields
        body["token"] = pair.token
        let path = "/api/gateways/" + pair.gateway + "/http/api/plugins/mac-tools/" + operation
        let value = try await web.callAsyncJavaScript(
            """
            if (location.origin !== 'http://localhost:9186') return null
            if (stop) globalThis.macPoll?.abort()
            const controller = new AbortController()
            if (poll) {
                globalThis.macPoll?.abort()
                globalThis.macPoll = controller
            }
            const timer = setTimeout(() => controller.abort(), poll ? 26000 : body.data ? 40000 : 8000)
            try {
                const r = await fetch(path, {method:'POST', mode:'same-origin', credentials:'same-origin',
                    redirect:'error', referrerPolicy:'origin', cache:'no-store', headers:{'Content-Type':'application/json'},
                    body:JSON.stringify(body), signal:controller.signal})
                if (!r.ok || !r.headers.get('Content-Type')?.includes('application/json')) return {transportError:r.status}
                return await r.json()
            } catch (error) {
                // WKWebView otherwise reports the same exception for lost replies and script bugs.
                if (error.name === 'AbortError' || error.name === 'TypeError') return {transportError:0}
                throw error
            } finally {
                clearTimeout(timer)
                if (globalThis.macPoll === controller) delete globalThis.macPoll
            }
            """, arguments: ["path": path, "body": body, "poll": operation == "poll", "stop": operation == "offline"],
            in: nil, contentWorld: .defaultClient)
        guard let result = value as? [String: Any] else { throw URLError(.badServerResponse) }
        if let code = result["transportError"] as? Int {
            throw NSError(domain: "MacWork.HTTP", code: code)
        }
        return result
    }

    /// Check both layers of authentication without claiming work or delivering a result.
    /// This identifier is outside the 32-hex-digit job namespace.
    func diagnose() async -> String {
        guard enabled else { return "disabled" }
        do {
            let reply = try await send("active", fields: ["id": "connection-check"])
            return reply["active"] as? Bool == false ? "paired" : "unexpected-response"
        } catch {
            let failure = error as NSError
            return "\(failure.domain) \(failure.code)"
        }
    }

    private func undelivered() {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Couldn't confirm delivery to Hermes"
        alert.informativeText = "The action ran on this Mac. Check the result before asking again. The app won’t repeat the action."
        alert.beginSheetModal(for: window)
    }
}
