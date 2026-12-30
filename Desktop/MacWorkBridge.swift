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
    private var polling: Task<Void, Never>?
    private var observingRoute: NSKeyValueObservation?
    private var ready = false
    private var enabled: Bool { UserDefaults.standard.object(forKey: Self.preference) as? Bool ?? true }
    private var live: Bool {
        enabled && ready && window?.isVisible == true && window?.isMiniaturized == false
            && web?.url.map(DesktopOrigin.route) == true
    }

    init?(window: NSWindow, web: WKWebView) {
        guard web.configuration.websiteDataStore.isPersistent,
              let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let file = root.appendingPathComponent("UsualBot/paired-mac.json")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600,
              let data = try? Data(contentsOf: file),
              let p = try? JSONDecoder().decode(Pair.self, from: data),
              p.token.range(of: "^[a-zA-Z0-9_-]{43}$", options: .regularExpression) != nil,
              p.gateway.range(of: "^[a-zA-Z0-9_-]{1,128}$", options: .regularExpression) != nil else { return nil }
        self.window = window
        self.web = web
        self.pair = p
        self.reviewer = MacTasks(window: window)
        super.init()
        let app = NSApp.mainMenu?.items.first?.submenu
        if let app {
            let item = NSMenuItem(title: "Allow Mac Action Requests", action: #selector(toggle(_:)), keyEquivalent: "")
            item.target = self
            item.state = enabled ? .on : .off
            item.toolTip = "Review each request on this Mac before it runs, and choose what to share."
            app.insertItem(item, at: min(5, app.numberOfItems))
        }
        let center = NotificationCenter.default
        for signal in [NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification] {
            center.addObserver(self, selector: #selector(stop), name: signal, object: window)
        }
        for signal in [NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification] {
            center.addObserver(self, selector: #selector(start), name: signal, object: window)
        }
        observingRoute = web.observe(\.url, options: [.old, .new]) { [weak self] _, change in
            if change.oldValue != change.newValue {
                Task { @MainActor in self?.reviewer.cancel() }
            }
        }
    }

    @objc private func toggle(_ item: NSMenuItem) {
        UserDefaults.standard.set(!enabled, forKey: Self.preference)
        item.state = enabled ? .on : .off
        if enabled { start() } else { stop() }
    }

    func setReady(_ value: Bool) {
        ready = value
        if value { start() } else { stop() }
    }

    @objc private func start() {
        guard live, polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled, let self {
                guard self.live else { self.polling = nil; return }
                do {
                    let payload = try await self.send("poll")
                    try Task.checkCancellation()
                    guard self.live else { self.polling = nil; return }
                    if let request = payload["request"] as? [String: Any],
                       let id = request["id"] as? String {
                        let route = self.web?.url
                        let result: [String: Any] = await withCheckedContinuation { continuation in
                            self.reviewer.review(request) { continuation.resume(returning: $0) }
                        }
                        try Task.checkCancellation()
                        guard self.live, self.web?.url == route else { continue }
                        let response = try await self.send("answer", fields: ["id": id, "result": result])
                        if response["accepted"] as? Bool != true && result["ok"] as? Bool == true {
                            self.undelivered()
                        }
                    }
                    // Back off even if an older server immediately returns an empty response.
                    try await Task.sleep(for: .milliseconds(450))
                } catch {
                    if Task.isCancelled { return }
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        }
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
        let value = try await web.callAsyncJavaScript("""
            if (location.origin !== 'http://localhost:9186') return null
            if (stop) globalThis.macPoll?.abort()
            const controller = new AbortController()
            if (poll) {
                globalThis.macPoll?.abort()
                globalThis.macPoll = controller
            }
            const timer = setTimeout(() => controller.abort(), poll ? 26000 : 8000)
            try {
                const r = await fetch(path, {method:'POST', mode:'same-origin', credentials:'same-origin',
                    redirect:'error', referrerPolicy:'origin', cache:'no-store', headers:{'Content-Type':'application/json'},
                    body:JSON.stringify(body), signal:controller.signal})
                if (!r.ok || !r.headers.get('Content-Type')?.includes('application/json')) return {transportError:r.status}
                return await r.json()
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
            let reply = try await send("answer", fields: [
                "id": "connection-check", "result": ["ok": false, "error": "invalid_request"] as [String: Any]
            ])
            return reply["accepted"] as? Bool == false ? "paired" : "unexpected-response"
        } catch {
            let failure = error as NSError
            return "\(failure.domain) \(failure.code)"
        }
    }

    private func undelivered() {
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Couldn't confirm delivery to Hermes"
        alert.informativeText = "Check the conversation before asking again. This Mac won’t resend the result."
        alert.beginSheetModal(for: window)
    }
}
