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
    func switchServer() { state.switchServer() }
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
            let ready = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Ready")
            try? Data(String(ProcessInfo.processInfo.processIdentifier).utf8).write(to: ready, options: .atomic)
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

    /// Switching ends the login, but leaves each confirmed account's work on the
    /// phone. Save edits and stop late writes before the new controller starts.
    func switchServer() {
        work?.cancel()
        work = nil
        connected = false
        model?.letGo()
        model = nil
        if let address = service.address { AppModel.phoneSignInEnded(at: address) }
        endSignIn(telling: signOutFailed, after: nil)
    }

    /// Explicit sign-out also removes the local copy.
    func leave() {
        work?.cancel()
        work = nil
        connected = false
        let old = model
        model = nil
        if old?.isSignedIn == true { old?.signOut() }
        // Also what was kept for it before this phone connected, or while it was signed out.
        if let address = service.address { AppModel.forgetPhone(at: address) }
        endSignIn(telling: signOutFailed, after: old?.signingOut)
    }

    /// The server ended the sign-in. What wasn't sent waits here for the same account.
    func expired() {
        work?.cancel()
        work = nil
        connected = false
        model = nil
        needsSignIn = true
        if let address = service.address { AppModel.phoneSignInEnded(at: address) }
        // No word if that fails: it's over there already.
        endSignIn(telling: nil, after: nil)
    }

    private func endSignIn(telling failed: ((PhoneSignOut) -> Void)?, after goodbye: Task<Void, Never>?) {
        let leaving = service
        leaving.forgetSignIn()
        // Signing in again on this screen starts afresh.
        service = PhoneService(server: leaving.server)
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
        model?.letGo()
        model = nil
        if let address = service.address { AppModel.phoneSignInEnded(at: address) }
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
                if Task.isCancelled { model.abandon(); return }
                self?.model = model
                self?.needsSignIn = false
            } catch {
                guard !Task.isCancelled else { return }
                let onlyCodes = service.server.takesOnlyCodes()
                switch error {
                case PhoneService.Failure.signIn:
                    self?.needsSignIn = true
                    if let address = service.address { AppModel.phoneSignInEnded(at: address) }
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

/// A saved private server may be unreachable away from its network. Never transfer its cookies
/// to the new address. Offer a fresh, explicit scan without making the person edit the old URL.
private struct PhoneRecovery: View {
    let state: PhoneState
    let receivingCode: Bool
    let problem: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDetails = false

    private var privateServer: Bool { state.service.server.isTailnet }
    private var scanFirst: Bool { privateServer || receivingCode }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }

    private var content: some View {
        VStack(spacing: 0) {
            Image("IoLaunch")
                .resizable().scaledToFill()
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
                .padding(.bottom, 24)
            Text(scanFirst ? "Connect to iolite" : "Can’t reach iolite")
                .font(.system(.title, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            if scanFirst {
                if privateServer && !receivingCode {
                    Text("Can’t reach your saved server. Scan a new code to connect from any network.")
                        .foregroundStyle(.secondary)
                        .padding(.top, 10)
                }
                VStack(spacing: 4) {
                    Text("On Mac or the web, open iolite’s **Settings**.")
                    Text("**General → Connect Phone by QR**")
                }
                .accessibilityElement(children: .combine)
                .padding(.top, 18)
            } else if let problem {
                Text(problem).padding(.top, 10)
            }
            VStack(spacing: 10) {
                if scanFirst {
                    action("Scan Code", icon: "qrcode.viewfinder", primary: true) { state.scanCode?() }
                }
                if !receivingCode {
                    action(
                        privateServer ? "Retry Private Connection" : "Try Again", icon: "arrow.clockwise",
                        primary: !scanFirst
                    ) { state.retry() }
                }
                if !scanFirst {
                    action("Scan Code", icon: "qrcode.viewfinder", primary: false) { state.scanCode?() }
                }
            }
            .padding(.top, 26)
            if let problem, scanFirst {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showDetails.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("Connection Details")
                        Image(systemName: "chevron.down").font(.caption2)
                            .rotationEffect(.degrees(showDetails ? 180 : 0))
                    }
                    .font(.subheadline).frame(minHeight: 44)
                }
                .accessibilityValue(showDetails ? "Expanded" : "Collapsed")
                if showDetails {
                    Text(problem).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button("Server Address") { state.changeServer?() }
                .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 340)
        .padding(.horizontal, 24).padding(.vertical, 26)
        .frame(maxWidth: .infinity)
    }

    private func action(_ title: LocalizedStringKey, icon: String, primary: Bool, perform: @escaping () -> Void)
        -> some View
    {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 36)
                .padding(.vertical, 8)
                .foregroundStyle(primary ? Color(uiColor: PhonePalette.ink) : Color.primary)
                .background(
                    primary ? Color(uiColor: PhonePalette.lilac) : Color(uiColor: .secondarySystemFill), in: Capsule()
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct PhoneWorkspace: View {
    let state: PhoneState
    @State private var keptEarlierDrafts = false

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
                    if state.model === model && model.drafts.leftOnPreviousServer { keptEarlierDrafts = true }
                }
                .alert("Earlier drafts stayed separate", isPresented: $keptEarlierDrafts) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("We couldn’t move them without risking your work. Sign in at the previous address to review them. Nothing was sent.")
                }
                .onChange(of: model.session) { _, value in
                    if case .signedOut = value {
                        if model.problemCode == .signIn(GatewayError.signInRequired) {
                            state.expired()
                        } else {
                            state.leave()
                            state.needsSignIn = true
                        }
                    }
                }
            } else if state.needsSignIn && state.service.server.takesOnlyCodes() && SetupController.canScan {
                PhoneRecovery(state: state, receivingCode: true, problem: state.problem)
            } else if state.needsSignIn {
                PhoneLogin(state: state)
            } else if let problem = state.problem, ServerAddress.pairHost != nil, SetupController.canScan {
                PhoneRecovery(state: state, receivingCode: false, problem: problem)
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
