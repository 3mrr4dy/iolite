import UIKit
import UsualUI
import HermesKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let root = RootController()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.tintColor = PhonePalette.accent
        window.rootViewController = root
        window.makeKeyAndVisible()
        self.window = window
        if let item = options.shortcutItem { _ = root.perform(item.type) }
    }

    func windowScene(
        _ scene: UIWindowScene, performActionFor item: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(root.perform(item.type))
    }

    func sceneWillEnterForeground(_ scene: UIScene) { root.conversation?.foreground(true) }
    func sceneDidEnterBackground(_ scene: UIScene) { root.conversation?.foreground(false) }
    func sceneWillResignActive(_ scene: UIScene) { root.conversation?.shield.resignActive() }
    func sceneDidBecomeActive(_ scene: UIScene) { root.conversation?.shield.becameActive() }
}

final class RootController: UIViewController {
    private(set) var conversation: ConversationController?
    private let savedAddress = "ServerAddress"

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        SetupIcons.image = { Hugeicons.uiImage($0, configuration: $1) }
        #if DEBUG && targetEnvironment(simulator)
            if let screen = ProcessInfo.processInfo.environment["USUALBOT_DEMO"] {
                let demo = ConversationController(demo: ())
                conversation = demo
                embed(demo)
                if screen == "NewSession" || screen == "Model" { demo.shortcut("newSession") }
                return
            }
        #endif
        if let saved = UserDefaults.standard.string(forKey: savedAddress), let address = try? ServerAddress(saved) {
            show(address)
        } else {
            let setup = SetupController(current: nil)
            setup.chosen = { [weak self] in self?.use($0) }
            setup.paired = { [weak self] in self?.use($0) }
            embed(setup)
        }
    }

    func perform(_ action: String) -> Bool {
        guard let conversation else { return false }
        switch action {
        case "bots", "newSession": conversation.shortcut(action)
        case "server": changeServer()
        case "reload": conversation.retry()
        default: return false
        }
        return true
    }

    /// `scanning`: to sign in again with a code, so the camera opens first.
    func changeServer(scanning: Bool = false) {
        guard let conversation, !conversation.shield.isLocked else { return }
        var host: UIViewController = self
        while let next = host.presentedViewController { host = next }
        guard !(host is UINavigationController && host.children.first is SetupController) else { return }
        let setup = SetupController(current: conversation.server, scansAtOnce: scanning)
        setup.chosen = { [weak self, weak host] address in
            if address == conversation.server {
                host?.dismiss(animated: true)
            } else {
                self?.dismiss(animated: true) { self?.use(address) }
            }
        }
        setup.paired = { [weak self] signIn in
            self?.dismiss(animated: true) { self?.use(signIn) }
        }
        host.present(UINavigationController(rootViewController: setup), animated: true)
    }

    private func use(_ address: ServerAddress) {
        conversation?.switchServer()
        UserDefaults.standard.set(address.origin, forKey: savedAddress)
        show(address)
    }

    /// Signed in with a code. On the same server the chats and drafts here stay: only the sign-in
    /// is replaced, and the old one is ended on the server once the new one is kept.
    private func use(_ signIn: PhonePairing.SignIn) {
        var old: [HTTPCookie] = []
        if let conversation, conversation.server == signIn.server {
            old = conversation.close()
        } else if let conversation {
            conversation.switchServer()
            if conversation.server.isTailnet, signIn.server.takesOnlyCodes(),
                let pin = Bundle.main.object(forInfoDictionaryKey: "IOLITE_DRAFT_MOVE") as? String, pin.count == 64,
                let old = try? GatewayAddress(parsing: conversation.server.origin),
                let new = try? GatewayAddress(parsing: signIn.server.origin)
            {
                AppModel.recordPhoneMove(from: old, to: new)
            }
        }
        signIn.keep()
        if !signIn.isSame(as: old) {
            let signOut = PhoneSignOut(server: signIn.server, cookies: old)
            PhoneBackground.run { _ = await signOut.run() }
        }
        PhoneService.skipMigration(of: signIn.server)
        UserDefaults.standard.set(signIn.server.origin, forKey: savedAddress)
        show(signIn.server)
    }

    private func show(_ address: ServerAddress) {
        let next = ConversationController(server: address)
        next.changeServer = { [weak self] in self?.changeServer() }
        next.scanCode = { [weak self] in self?.changeServer(scanning: true) }
        next.signOutFailed = { [weak self] in self?.signOutFailed($0) }
        conversation = next
        embed(next)
    }

    private func signOutFailed(_ signOut: PhoneSignOut) {
        var host: UIViewController = self
        while let next = host.presentedViewController, !next.isBeingDismissed { host = next }
        let alert = UIAlertController(
            title: "Signed out on this device only",
            message: "Your server couldn’t be reached, so it still counts this device as signed in. Your sign-in was removed from here.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        alert.addAction(
            UIAlertAction(title: "Try Again", style: .default) { [weak self] _ in
                PhoneBackground.run { if await !signOut.run() { self?.signOutFailed(signOut) } }
            })
        host.present(alert, animated: true)
    }

    private func embed(_ child: UIViewController) {
        for old in children {
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(child.view)
        child.didMove(toParent: self)
    }
}
