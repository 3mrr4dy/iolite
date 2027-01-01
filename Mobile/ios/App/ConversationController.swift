import HermesKit
import SwiftUI
import UIKit
import UsualUI

/// Own one native model per chosen server. Restoring and authenticating never
/// recreate a live model when the app comes back into the foreground.
@MainActor
final class ConversationController: UIHostingController<PhoneWorkspace> {
    let server: ServerAddress
    private let state: PhoneState
    var shield: PhoneShield { state.shield }
    var changeServer: (() -> Void)? {
        didSet { state.changeServer = changeServer }
    }
    var scanCode: (() -> Void)? {
        didSet { state.scanCode = scanCode }
    }

    /// The sign-in is off this phone, but its server couldn't be told.
    var signOutFailed: ((PhoneSignOut) -> Void)? {
        didSet { state.signOutFailed = signOutFailed }
    }

    init(server: ServerAddress) {
        self.server = server
        state = PhoneState(server: server)
        super.init(rootView: PhoneWorkspace(state: state))
    }

    #if DEBUG && targetEnvironment(simulator)
        convenience init(demo: Void) {
            self.init(server: try! ServerAddress("https://preview.example.ts.net"))
            let model = AppModel.demo()
            let screen = ProcessInfo.processInfo.environment["USUALBOT_DEMO"]
            if screen == "Conversation" {
                model.requestedContactID = model.sidebarContacts.first?.id
            } else if screen == "Assistant", let home = model.gateways.last {
                model.switchTo(home.id)
                model.requestedContactID = model.sidebarContacts.first(where: \.isMainBot)?.id
            }
            state.model = model
            if screen == "Streaming" {
                // AppModel.demo() owns this isolated thread. Never send on a real model.
                Task { @MainActor in
                    await model.sessions.refresh()
                    guard let row = model.sessionRows.first, let contact = model.sessionContact(for: row.id) else {
                        return
                    }
                    model.requestedContactID = row.id
                    try? await Task.sleep(for: .seconds(3))
                    model.thread(for: contact).send("إيه نتيجة التجربة؟")
                }
            }
        }
    #endif

    @MainActor required dynamic init?(coder: NSCoder) { nil }
    func shortcut(_ name: String) { state.shortcut(name) }
    func leave() { state.leave() }
    func close() -> [HTTPCookie] { state.close() }
    func retry() { state.retry() }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        shield.attach(to: view.window)
    }

    func foreground(_ active: Bool) {
        state.model?.setForeground(active)
        if !active {
            shield.background()
            state.service.saveSignIn()
        }
    }
}

@MainActor @Observable
final class PhoneState {
    private(set) var service: PhoneService
    let presenter = SignInSheet()
    let shield = PhoneShield()
    var model: AppModel? {
        didSet { shield.bind(model?.lock) }
    }
    var changeServer: (() -> Void)?
    var scanCode: (() -> Void)?
    var signOutFailed: ((PhoneSignOut) -> Void)?
    var connecting = true
    var needsSignIn = false
    var problem: String?
    private var queued: String?
    private var connected = false
    private var work: Task<Void, Never>?

    init(server: ServerAddress) { service = PhoneService(server: server) }

    func appeared() {
        connected = true
        #if DEBUG && targetEnvironment(simulator)
            // ci.sh takes its screenshots once this is there.
            FileManager.default.createFile(atPath: NSTemporaryDirectory() + "Ready", contents: nil)
        #endif
        if let queued { shortcut(queued) }
    }

    func shortcut(_ item: String) {
        guard connected else { queued = item; return }
        if let lock = model?.lock, lock.isLocked {
            lock.afterUnlock { [weak self] in self?.shortcut(item) }
            return
        }
        queued = nil
        NotificationCenter.default.post(
            name: Notification.Name(item == "newSession" ? "UsualBotOpenSessions" : "UsualBotOpenBots"),
            object: nil)
    }

    func retry() {
        if let model { model.reconnect() } else { connect() }
    }

    /// Signs out, here at once and then on the server.
    func leave() {
        work?.cancel()
        work = nil
        connected = false
        let old = model
        model = nil
        if old?.isSignedIn == true { old?.signOut() }
        let leaving = service
        leaving.forgetSignIn()
        // Signing in again on this screen starts afresh.
        service = PhoneService(server: leaving.server)
        // One the server ended needs no word about it.
        let failed = old?.problemCode == .signIn(GatewayError.signInRequired) ? nil : signOutFailed
        let goodbye = old?.signingOut
        PhoneBackground.run {
            if let goodbye { await PhoneSignOut.wait(for: goodbye, atMost: .seconds(6)) }
            let signOut = PhoneSignOut(server: leaving.server, cookies: leaving.close())
            if await !signOut.run() { failed?(signOut) }
        }
    }

    /// Makes way for a new sign-in on the same server, with this phone's copy of its chats kept.
    /// Answers with the old sign-in, to end once the new one is kept.
    func close() -> [HTTPCookie] {
        work?.cancel()
        work = nil
        connected = false
        model?.setForeground(false)
        model = nil
        return service.close()
    }

    func connect(user: String? = nil, password: String? = nil) {
        guard work == nil, model == nil else { return }
        connecting = true
        problem = nil
        work = Task { [weak self, service] in
            do {
                await service.migrate()
                if let user, let password { try await service.signIn(user: user, password: password) }
                try Task.checkCancellation()
                let model = try await service.connect()
                if Task.isCancelled { model.setForeground(false); return }
                self?.model = model
                self?.needsSignIn = false
            } catch {
                guard !Task.isCancelled else { return }
                let onlyCodes = service.server.takesOnlyCodes()
                switch error {
                case PhoneService.Failure.signIn:
                    self?.needsSignIn = true
                    if user != nil { self?.problem = "Hermes couldn’t verify that username and password." }
                case PhoneService.Failure.rateLimit:
                    self?.problem = "Too many attempts. Wait a moment before signing in again."
                case PhoneService.Failure.unsupported:
                    self?.problem = "This server doesn’t offer password sign-in."
                case PhoneService.Failure.wrongServer:
                    self?.problem =
                        onlyCodes
                        ? "Check that iolite on Mac or the web is connected to one gateway."
                        : "Check the server address, Tailscale account and connected gateway."
                default:
                    self?.problem =
                        onlyCodes
                        ? "Can’t reach your server. Check your internet connection."
                        : "Can’t reach your server. Check Tailscale and your internet connection."
                }
            }
            self?.connecting = false
            self?.work = nil
        }
    }
}

/// Lets a sign-out finish when the app is left right after it.
@MainActor
enum PhoneBackground {
    @MainActor private final class Pass {
        var id = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }

    static func run(_ work: @escaping @MainActor () async -> Void) {
        let pass = Pass()
        pass.id = UIApplication.shared.beginBackgroundTask(withName: "Sign out") { pass.end() }
        Task {
            await work()
            pass.end()
        }
    }
}

struct PhoneWorkspace: View {
    let state: PhoneState

    var body: some View {
        Group {
            if let model = state.model {
                UsualUI.RootView(model: model, presenter: state.presenter) {
                    Button("Server Address") { state.changeServer?() }
                } gatewayMenu: {
                    Button("Server Address") { state.changeServer?() }
                }
                .task {
                    model.watchNetwork()
                    await Task.yield()
                    state.appeared()
                }
                .onChange(of: model.session) { _, value in
                    if case .signedOut = value {
                        state.leave()
                        state.needsSignIn = true
                    }
                }
            } else if state.needsSignIn {
                PhoneLogin(state: state)
            } else if let problem = state.problem {
                ContentUnavailableView {
                    Label("Can’t connect", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(problem)
                } actions: {
                    Button("Try Again") { state.retry() }.buttonStyle(.borderedProminent)
                    Button("Server Address") { state.changeServer?() }
                }
            } else {
                ProgressView("Connecting…")
            }
        }
        .task { if state.model == nil { state.connect() } }
    }
}
