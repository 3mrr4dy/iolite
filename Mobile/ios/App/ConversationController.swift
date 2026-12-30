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

    init(server: ServerAddress) {
        self.server = server
        state = PhoneState(server: server)
        super.init(rootView: PhoneWorkspace(state: state))
    }

    #if DEBUG && targetEnvironment(simulator)
        convenience init(demo: Void) {
            self.init(server: try! ServerAddress("https://preview.example.ts.net"))
            let screen = ProcessInfo.processInfo.environment["USUALBOT_DEMO"]
            if screen == "Login" || screen == "Offline" {
                state.connecting = false
                state.needsSignIn = screen == "Login"
                state.problem = screen == "Offline" ? "Check Tailscale and your internet connection." : nil
                return
            }
            let model = AppModel.demo(longConversations: screen == "History")
            if screen == "History" {
                model.requestedContactID = "atlas"
            } else if screen == "Conversation" {
                model.requestedContactID = model.sidebarContacts.first?.id
            } else if screen == "Assistant" || screen == "Arabic", let home = model.gateways.last {
                model.switchTo(home.id)
                model.requestedContactID = model.sidebarContacts.first(where: \.isMainBot)?.id
            }
            state.model = model
        }
    #endif

    @MainActor required dynamic init?(coder: NSCoder) { nil }
    func shortcut(_ name: String) { state.shortcut(name) }
    func leave() { state.leave() }
    func retry() { state.retry() }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        shield.attach(to: view.window)
        if view.window?.windowScene?.activationState == .foregroundActive { state.phase = .active }
    }

    func foreground(_ active: Bool) {
        // Covered before anything else is drawn or saved.
        if !active { shield.background() }
        state.phase = active ? .inactive : .background
        state.foreground(active)
    }

    func resignActive() {
        shield.resignActive()
        state.phase = .inactive
    }

    func becameActive() {
        state.phase = .active
        shield.becameActive()
    }
}

@MainActor @Observable
final class PhoneState {
    let service: PhoneService
    let presenter = SignInSheet()
    let shield = PhoneShield()
    var model: AppModel? {
        didSet { shield.bind(model?.lock) }
    }
    var changeServer: (() -> Void)?
    /// The scene's, handed to SwiftUI, which only follows it by itself in an app of its own.
    var phase = ScenePhase.inactive
    var connecting = true
    var needsSignIn = false
    var problem: String?
    /// The server is only out of reach, so it's asked again by itself.
    private(set) var retriesAlone = false
    /// Failures in a row, for how long to wait before the next try.
    private(set) var failures = 0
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

    func foreground(_ active: Bool) {
        if let model { model.setForeground(active) } else if active { retryAlone() }
    }

    /// Asks again without taking away the page that says why it can't connect.
    func retryAlone() {
        guard retriesAlone, !needsSignIn else { return }
        connect()
    }

    func leave() {
        work?.cancel()
        work = nil
        connected = false
        connecting = false
        problem = nil
        retriesAlone = false
        let old = model
        model = nil
        if old?.isSignedIn == true { old?.signOut() }
        service.clearSignIn()
    }

    /// Nothing of an account shows, and nothing of it is sent, until the server has said it's the
    /// one signed in.
    func connect(user: String? = nil, password: String? = nil) {
        #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["USUALBOT_DEMO"] != nil { return }
        #endif
        guard work == nil, model == nil else { return }
        connecting = true
        if user != nil { problem = nil }
        work = Task { [weak self, service] in
            do {
                await service.migrate()
                if let user, let password { try await service.signIn(user: user, password: password) }
                try Task.checkCancellation()
                let (identity, kept) = try await service.verified()
                let model = try await service.open(identity, kept: kept)
                // Left meanwhile: whatever took over has its own work, which this mustn't touch.
                guard let self, !Task.isCancelled else {
                    model.setForeground(false)
                    return
                }
                service.remember(identity)
                needsSignIn = false
                finished(nil)
                // Gone to the Home Screen while it connected.
                if UIApplication.shared.applicationState == .background { model.setForeground(false) }
                self.model = model
            } catch {
                guard let self, !Task.isCancelled else { return }
                failed(error, signingIn: user != nil)
            }
        }
    }

    private func finished(_ problem: String?) {
        self.problem = problem
        connecting = false
        retriesAlone = false
        failures = problem == nil ? 0 : failures + 1
        work = nil
    }

    private func failed(_ error: any Error, signingIn: Bool) {
        switch error {
        case PhoneService.Failure.signIn:
            // Signed out, or somebody else's sign-in is gone: the next launch starts clean.
            service.clearSignIn()
            needsSignIn = true
            finished(signingIn ? "Hermes couldn’t verify that username and password." : nil)
        case PhoneService.Failure.rateLimit:
            finished("Too many attempts. Wait a moment before signing in again.")
        case PhoneService.Failure.unsupported:
            finished("This server doesn’t offer password sign-in.")
        case PhoneService.Failure.wrongServer:
            finished("Check the server address, Tailscale account and connected gateway.")
        default:
            finished("Can’t reach your server. Check Tailscale and your internet connection.")
            retriesAlone = true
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
                // Another sign-in's model is another page: its own watch, selection and drafts.
                .id(ObjectIdentifier(model))
                .onChange(of: model.session) { _, value in
                    if case .signedOut = value {
                        state.leave()
                        state.needsSignIn = true
                    }
                }
            } else if state.needsSignIn {
                PhoneLogin(state: state)
            } else if let problem = state.problem {
                PhoneAccessPage(state: state, title: "Can’t connect") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: problem)
                        if state.retriesAlone {
                            Text("We’ll retry automatically while the app is open.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    PhoneContinue(title: "Try Again", working: state.connecting) { state.retry() }
                }
                .task(id: state.failures) {
                    guard state.retriesAlone, state.phase != .background else { return }
                    try? await Task.sleep(for: PhoneLaunch.retryDelay(after: state.failures))
                    if !Task.isCancelled, state.phase != .background { state.retryAlone() }
                }
            } else {
                PhoneConnecting()
            }
        }
        .environment(\.scenePhase, state.phase)
        .task { if state.model == nil { state.connect() } }
    }
}

/// The launch screen's own picture in its own place, so opening the app is one still page until the
/// chats are there. It says it's connecting only once that takes a while.
private struct PhoneConnecting: View {
    @State private var isSlow = false

    var body: some View {
        Image("IoLaunch")
            .frame(width: 120, height: 120)
            .accessibilityHidden(true)
            .overlay(alignment: .top) {
                ProgressView("Connecting…")
                    .fixedSize()
                    .offset(y: 144)
                    .opacity(isSlow ? 1 : 0)
                    // Heard at once, though it's drawn later.
                    .accessibilityHidden(false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .systemBackground))
            .ignoresSafeArea()
            .task {
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { isSlow = true }
            }
    }
}
