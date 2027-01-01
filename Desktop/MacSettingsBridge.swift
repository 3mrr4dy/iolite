import AppKit
import WebKit

/// The signed Settings page renders the controls. Only this isolated WebKit
/// world handles native input. There is no page-world policy setter.
@MainActor
final class MacSettingsBridge {
    static let name = "ioliteMacPreferences"

    static func install(on controller: WKUserContentController, handler: WKScriptMessageHandlerWithReply) {
        let world = WKContentWorld.world(name: "iolite.settings")
        controller.addScriptMessageHandler(handler, contentWorld: world, name: name)
        let script = """
            (() => {
              if (location.origin !== 'http://localhost:9186') return
              const host = window.webkit.messageHandlers.ioliteMacPreferences
              let current = 0
              let writing = false
              async function send(action, value = '') {
                if (writing) return
                const path = location.pathname
                const request = ++current
                writing = action !== 'read'
                let state = null
                try { state = await host.postMessage({ action, value }) } catch {}
                finally { writing = false }
                if (current !== request) return
                if (location.pathname === path) {
                  document.dispatchEvent(new CustomEvent('iolite:mac-state', {detail: JSON.stringify(state)}))
                } else if (location.pathname.startsWith('/settings')) {
                  send('read')
                }
              }
              document.addEventListener('iolite:mac-query', () => send('read'))
              document.addEventListener('click', event => {
                if (!event.isTrusted || event.button !== 0 || !(event.target instanceof Element)) return
                const stop = event.target.closest('button[data-stop-command]')
                if (stop && !stop.disabled && stop.closest('.activity-line')) {
                  host.postMessage({action: 'stopCommand', value: stop.dataset.stopCommand}).catch(() => {})
                  return
                }
                const el = event.target.closest('button[data-mac-access]')
                if (!el || el.disabled || !el.closest('.settings-page')) return
                send(el.dataset.macAccess, el.dataset.macKey || '')
              }, true)
              document.addEventListener('change', event => {
                const el = event.target
                if (!event.isTrusted || !(el instanceof HTMLSelectElement) || el.disabled ||
                    !el.dataset.macAccess || !el.closest('.settings-page')) return
                send(el.dataset.macAccess, el.value)
              }, true)
            })()
            """
        controller.addUserScript(
            WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
    }

    private weak var web: WKWebView?
    private weak var menus: MacMenus?
    private weak var work: MacWorkBridge?
    private let policy: MacPolicy
    private let demo: Bool
    private var sampleEnabled = true
    private var sampleShortcut: String? = "⌥Space"
    private var busy = false
    private var connected = false
    private var lastProbe = Date.distantPast
    private var probing = false
    private var trusted: Bool?
    private var checkingTrust = false
    private var requestedAX = false
    private var enabled: Bool { demo ? sampleEnabled : work?.enabled == true }
    private var path: String? {
        guard let url = web?.url, DesktopOrigin.route(url) else { return nil }
        return url.path
    }

    init(web: WKWebView, menus: MacMenus, work: MacWorkBridge?, demo: Bool) {
        self.web = web
        self.menus = menus
        self.work = work
        self.demo = demo
        policy = work?.policy ?? MacPolicy()
        connected = demo
        menus.stopCommand = { [weak work] in work?.stopCommand($0) }
        work?.commandChanged = { [weak menus, weak web] token in
            menus?.commandChanged(token)
            web?.callAsyncJavaScript("""
                const root = document.documentElement
                if (token) root.dataset.macCommand = token
                else delete root.dataset.macCommand
                document.dispatchEvent(new Event('iolite:command'))
                """, arguments: ["token": token ?? ""], in: nil, in: .world(name: "iolite.settings"),
                completionHandler: nil)
        }
    }

    func receive(_ body: Any, reply: @escaping (Any?, String?) -> Void) {
        guard let message = body as? [String: String], let action = message["action"],
            let value = message["value"], let path else { return reply(nil, "Invalid request") }
        if action == "stopCommand" {
            work?.stopCommand(value)
            return reply(nil, nil)
        }
        guard ["/settings", "/settings/general", "/settings/mac-access"].contains(path)
        else { return reply(nil, "Outside Settings") }
        let access = path == "/settings/mac-access"
        if action == "read" {
            if access { checkConnection(); checkTrust() }
            return reply(snapshot(access: access), nil)
        }
        guard !busy, let window = web?.window, window.isVisible, !window.isMiniaturized,
            window.attachedSheet == nil
        else { return reply(snapshot(access: access), nil) }
        if !access {
            guard action == "shortcutOn" || action == "shortcutOff" else { return reply(nil, "Unknown setting") }
            if demo {
                sampleShortcut = action == "shortcutOn" ? "⌥Space" : nil
            } else {
                menus?.setShortcut(action == "shortcutOn")
            }
            return reply(snapshot(access: false), nil)
        }
        guard demo || work != nil else { return reply(nil, "This Mac is not paired") }
        busy = true
        Task {
            if self.path == path {
                await change(action, value: value, window: window)
            }
            busy = false
            reply(snapshot(access: true), nil)
        }
    }

    // A slow or unreachable gateway must not delay local controls, especially Off.
    private func checkConnection() {
        guard let work, enabled, !probing, Date().timeIntervalSince(lastProbe) > 2 else { return }
        probing = true
        Task {
            connected = await work.diagnose() == "paired"
            probing = false
            lastProbe = Date()
            guard path == "/settings/mac-access" else { return }
            _ = try? await web?.evaluateJavaScript("document.dispatchEvent(new Event('iolite:mac-query'))")
        }
    }

    private func checkTrust() {
        guard !demo, enabled, policy.userAccount, !checkingTrust else { return }
        checkingTrust = true
        Task {
            defer { checkingTrust = false }
            let session = MacCommandSession(userAccount: true)
            defer { session.close() }
            let result = try? await session.accessibility()
            guard policy.userAccount, result != trusted else { return }
            trusted = result
            guard path == "/settings/mac-access" else { return }
            _ = try? await web?.evaluateJavaScript("document.dispatchEvent(new Event('iolite:mac-query'))")
        }
    }

    private static let kinds: [String: MacPolicy.Kind] = [
        "system": .system, "read": .read, "write": .write, "application": .application, "window": .window, "command": .command,
    ]
    private static let computerUseModes: [String: MacPolicy.ComputerUse] = [
        "off": .off, "foreground": .foreground, "background": .background,
    ]
    private static let decisions: [String: MacPolicy.Decision] = ["ask": .ask, "deny": .deny, "allow": .allow]

    private func snapshot(access: Bool) -> [String: Any] {
        let s = access ? policy.settings : MacPolicy.Settings()
        var overrides: [String: String] = [:]
        for (key, kind) in Self.kinds {
            if let choice = s.overrides[kind.rawValue] { overrides[key] = String(describing: choice) }
        }
        let apps = s.appRules.keys.sorted().map {
            ["key": $0, "decision": String(describing: s.appRules[$0] ?? .ask)]
        }
        func text(_ string: String?) -> Any { if let string { return string }; return NSNull() }
        return [
            "paired": demo || work != nil, "connected": connected && enabled, "checking": probing && enabled,
            "enabled": enabled, "accessibility": (trusted as Any?) ?? NSNull(),
            "account": access && policy.userAccount,
            "computerUse": text(access && policy.userAccount ? String(describing: s.computerUse) : nil),
            "screenCapture": access && !demo && policy.userAccount && CGPreflightScreenCaptureAccess(),
            "folder": text(access && !policy.userAccount ? policy.verifiedFolder?.lastPathComponent : nil),
            "remembered": s.bookmark != nil, "warning": text(access ? policy.warning : nil),
            "decision": String(describing: s.device), "reviewChanges": s.reviewChanges, "preview": s.preview,
            "overrides": overrides, "commandCount": s.exceptions.count, "apps": apps, "busy": busy,
            "shortcut": text(demo ? sampleShortcut : menus?.shortcut),
        ]
    }

    private func change(_ action: String, value: String, window: NSWindow) async {
        switch action {
        case "enable", "disable":
            sampleEnabled = action == "enable"
            work?.setEnabled(sampleEnabled)
            if sampleEnabled { lastProbe = .distantPast; checkConnection() }
        case "account" where !policy.userAccount:
            let alert = NSAlert()
            alert.messageText = "Let Hermes work as your Mac user?"
            alert.informativeText =
                "Commands can read, change or delete files across your account, use network connections and use configured tools such as SSH. Results go to the paired chat. Always Allow runs requests without further review. Choose Project folder to revoke account access."
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: "Ask Every Time").keyEquivalent = ""
            alert.addButton(withTitle: "Always Allow").keyEquivalent = ""
            alert.window.defaultButtonCell = nil
            let answer = await alert.beginSheetModal(for: window)
            guard path == "/settings/mac-access" else { return }
            if answer == .alertSecondButtonReturn { policy.useAccount(.ask) }
            if answer == .alertThirdButtonReturn { policy.useAccount(.allow) }
            checkTrust()
        case "screenCapture" where !demo && enabled && policy.userAccount:
            if !CGRequestScreenCaptureAccess(),
                let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        case "accessibility" where !demo && enabled && policy.userAccount:
            let session = MacCommandSession(userAccount: true)
            defer { session.close() }
            // The system can display its own asynchronous prompt. Opening a second
            // Settings window immediately would cover that prompt.
            trusted = try? await session.accessibility(prompt: !requestedAX)
            if !requestedAX { requestedAX = true; return }
            if trusted != true, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        case "computerUse" where policy.userAccount && policy.settings.device != .deny:
            guard let mode = Self.computerUseModes[value], mode != policy.settings.computerUse else { return }
            policy.change { $0.computerUse = mode }
        case "project":
            trusted = nil
            policy.useProject()
        case "choose" where !policy.userAccount:
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.prompt = "Use Project"
            let remember = NSButton(
                checkboxWithTitle: "Remember this folder after quitting iolite", target: nil, action: nil)
            remember.sizeToFit()
            panel.accessoryView = remember
            panel.isAccessoryViewDisclosed = true
            guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url,
                path == "/settings/mac-access"
            else { return }
            policy.select(url, remember: remember.state == .on)
        case "forget": policy.forget()
        case "reviewOn", "reviewOff": policy.change { $0.reviewChanges = action == "reviewOn" }
        case "previewOn", "previewOff": policy.change { $0.preview = action == "previewOn" }
        case "clearCommands": policy.change { $0.exceptions.removeAll() }
        case "removeApp" where policy.settings.appRules[value] != nil:
            policy.change { $0.appRules.removeValue(forKey: value) }
        case "reset":
            let alert = NSAlert()
            alert.messageText = "Reset Mac access?"
            alert.informativeText =
                "Forget the project folder and saved decisions, revoke account access and ask every time."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Reset").hasDestructiveAction = true
            if await alert.beginSheetModal(for: window) == .alertSecondButtonReturn, path == "/settings/mac-access" {
                policy.reset()
            }
        default:
            if action == "decision", let choice = Self.decisions[value], choice != policy.settings.device {
                policy.change { $0.device = choice }
            } else if action.hasPrefix("kind:"), let kind = Self.kinds[String(action.dropFirst(5))],
                policy.settings.device != .deny, kind != .window || policy.userAccount,
                policy.userAccount || !kind.needsFolder || policy.verifiedFolder != nil,
                value == "default" || Self.decisions[value] != nil
            {
                policy.change {
                    $0.overrides[kind.rawValue] = Self.decisions[value]
                    if kind == .command { $0.exceptions.removeAll() }
                    if kind == .application || kind == .window {
                        let operations = kind == .window ? ["inspect", "press", "set_text", "foreground"] + WindowInput.operations : ["open", "activate", "status"]
                        $0.appRules = $0.appRules.filter { key, _ in
                            !operations.contains { key.hasPrefix($0 + " ") }
                        }
                    }
                }
            }
        }
    }
}
