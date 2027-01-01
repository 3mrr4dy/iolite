import AppKit
import WebKit

@main @MainActor
final class Application: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    static let shared = Application()
    static func main() {
        let app = NSApplication.shared
        NSWindow.allowsAutomaticWindowTabbing = false
        app.setActivationPolicy(.regular)
        app.delegate = shared
        app.run()
    }

    let selfTest = CommandLine.arguments.contains("--self-test")
    let demo = CommandLine.arguments.contains("--demo") || CommandLine.arguments.contains("--self-test")
    private let assets = BundleAssets(Bundle.main.resourceURL!.appendingPathComponent("Web"))
    private(set) var web: WKWebView!
    private(set) var window: ConversationWindow!
    private var menus: MacMenus!
    private var localWork: MacWorkBridge?
    private var settings: MacSettingsBridge!
    private var login: SignIn?
    private var alerts: MacAlerts!
    let transfers = Downloads()
    private var lastTermination: Date?
    private var ready = false
    private var pendingLink: (String, String)?
    private var expired = false
    var expected: URL?
    private var titleWatch: NSKeyValueObservation?
    private var restoreURL: URL {
        if demo { return DesktopOrigin.relay.appendingPathComponent("g/demo-work/c/forge") }
        if let path = UserDefaults.standard.string(forKey: "DesktopRoute"), let saved = URL(string: path), DesktopOrigin.route(saved) { return saved }
        return DesktopOrigin.relay
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if !demo {
            alerts = MacAlerts { [weak self] gateway, chat in self?.open(gateway, chat) }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = WKWebViewConfiguration()
        if demo {
            config.websiteDataStore = .nonPersistent()
            config.userContentController.addUserScript(WKUserScript(source: "window.usualDemo = true", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        } else {
            #if PUBLIC_IOLITE
            // Only a locally provisioned host can be shown in a pairing QR.
            if let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
                let url = try? String(contentsOf: dir.appendingPathComponent("UsualBot/phone-origin"), encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                url.count <= 261, url.range(of: #"^https://[a-z0-9.-]+$"#, options: .regularExpression) != nil {
                let script = "if(location.origin==='http://localhost:9186')Object.defineProperty(window,'iolitePublicOrigin',{value:'\\(url)'})"
                config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            #endif
            // Start the existing read while WebKit parses the local app. No second
            // network stack or cookie copy. A reload gets its own one-use promise.
            config.userContentController.addUserScript(WKUserScript(source: """
                if (location.origin === 'http://localhost:9186') {
                    window.usualOpening = fetch('/api/app').catch(() => null)
                }
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "macAlerts")
        }
        MacSettingsBridge.install(on: config.userContentController, handler: self)
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.setURLSchemeHandler(assets, forURLScheme: DesktopOrigin.scheme)
        config.userContentController.add(self, name: "usualDesktop")
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        window = ConversationWindow(page: web)
        window.center()
        if !demo { window.setFrameAutosaveName("UsualBotShared") }
        applyAppearance(NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        titleWatch = web.observe(\.title, options: [.new]) { [weak self] view, _ in
            MainActor.assumeIsolated { self?.window.title = view.title ?? "iolite" }
        }
        menus = MacMenus(webView: web, show: { [weak self] in self?.show() },
                         reload: { [weak self] in self?.reload() }, signIn: { [weak self] in self?.signIn() })
        menus.install(systemIntegration: !selfTest)
        if !demo && !CommandLine.arguments.contains("--check-status") {
            localWork = MacWorkBridge(window: window, web: web)
        }
        settings = MacSettingsBridge(web: web, menus: menus, work: localWork, demo: demo)
        show()
        #if DESKTOP_CHECKS
        DesktopChecks.start(self)
        #else
        if selfTest { DesktopChecks.start(self) }
        #endif
        if !demo && CommandLine.arguments.contains("--check-status") {
            DesktopChecks.connection(web)
        }
        load(restoreURL)
    }

    private func applyAppearance(_ dark: Bool) {
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.backgroundColor = dark ? NSColor(srgbRed: 14/255, green: 14/255, blue: 14/255, alpha: 1) :
            NSColor(srgbRed: 246/255, green: 244/255, blue: 240/255, alpha: 1)
        web.underPageBackgroundColor = window.backgroundColor
    }

    func load(_ url: URL) {
        localWork?.setReady(false)
        ready = false
        expired = false
        alerts?.pageLeft()
        expected = url
        do { try assets.load(in: web, at: url, demo: demo) }
        catch { failure("The bundled interface couldn’t be opened. Reinstall iolite.") }
    }

    func reload() {
        if let url = web.url, DesktopOrigin.route(url) { load(url) }
        else { load(restoreURL) }
    }

    func show() {
        NSApp.unhide(nil)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func signIn() {
        guard !demo else { return }
        show()
        guard login == nil, window.attachedSheet == nil else { return }
        login = SignIn(store: web.configuration.websiteDataStore)
        login?.present(in: window) { [weak self] authenticated in
            self?.login = nil
            self?.expired = false
            if authenticated { self?.reload() }
        }
    }

    func failure(_ description: String) {
        guard window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "iolite"
        alert.informativeText = description
        alert.addButton(withTitle: "Reload")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.reload() }
        }
    }

    func rendererExited() {
        let recent = lastTermination.map { Date().timeIntervalSince($0) < 30 } ?? false
        lastTermination = Date()
        if recent { failure("The conversation window stopped responding. Reload it to reconnect.") }
        else { reload() }
    }

    private func trusted(_ message: WKScriptMessage) -> Bool {
        let origin = message.frameInfo.securityOrigin
        return message.webView === web && message.frameInfo.isMainFrame &&
            origin.protocol == "http" && origin.host == "localhost" && origin.port == 9186
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        if message.name == MacSettingsBridge.name {
            guard trusted(message), ready, !expired, let settings else { return replyHandler(nil, "Settings unavailable") }
            settings.receive(message.body, reply: replyHandler)
            return
        }
        guard trusted(message), let alerts, message.name == "macAlerts" else { return replyHandler(nil, "Not available") }
        alerts.receive(message.body, reply: replyHandler)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard trusted(message), message.name == "usualDesktop" else { return }
        switch message.body as? String {
        case "drag": window.dragFromHeader()
        case "dark": applyAppearance(true)
        case "light": applyAppearance(false)
        case "signin": signIn()
        case "retry": reload()
        case "ready":
            ready = true
            localWork?.setReady(true)
            if let link = pendingLink { pendingLink = nil; open(link.0, link.1) }
        case "expired":
            guard !expired, !demo, !CommandLine.arguments.contains("--check-status") else { return }
            localWork?.setReady(false)
            expired = true
            if NSApp.isActive { signIn() }
        default: break
        }
    }

    private func open(_ gateway: String, _ chat: String) {
        guard ready else { pendingLink = (gateway, chat); return }
        show()
        web.callAsyncJavaScript("""
            const id = gateway || location.pathname.split('/')[2];
            if (id) window.dispatchEvent(new CustomEvent('usualbot:mac-open', {detail:{gateway:id,chat}}))
            """, arguments: ["gateway": gateway, "chat": chat], in: nil, in: .page) { _ in }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first, url.scheme == "usualbot", url.host == "chat",
              let id = url.pathComponents.last, id != "/", !id.isEmpty else { return }
        open("", id)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if expired && window?.attachedSheet == nil { signIn() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !demo, let url = web.url, DesktopOrigin.route(url) {
            UserDefaults.standard.set(url.absoluteString, forKey: "DesktopRoute")
        }
        localWork?.setReady(false)
        menus?.uninstall()
        alerts?.pageLeft()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { menus?.dockMenu() }
}
