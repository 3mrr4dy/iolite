import HermesKit
import SwiftUI
import UIKit
import UsualUI

/// Cover presented sheets and the keyboard as well as the chat. This scene
/// owns the cover, so reconnecting never installs more lifecycle observers.
@MainActor
final class PhoneShield {
    private weak var window: UIWindow?
    /// Made once for a lock and kept, hidden: made anew each time the app left the screen, it held
    /// up the way to the Home Screen.
    private var cover: UIWindow?
    private var snapshot: UIWindow?
    private var lock: AppLock?
    private var away = false
    var isLocked: Bool { lock?.isLocked == true }

    func attach(to window: UIWindow?) {
        self.window = window
        if window?.windowScene?.activationState == .foregroundActive {
            becameActive()
        } else {
            update()
        }
    }

    func bind(_ next: AppLock?) {
        guard lock !== next else { return }
        lock = next
        hide()
        cover = nil
        snapshot = nil
        guard let next else { return }
        watch(next)
        attach(to: window)
    }

    func resignActive() {
        guard lock?.isOn == true, lock?.isAsking == false else { return }
        away = true
        update()
    }

    func background() {
        away = true
        lock?.wentAway()
        update()
    }

    func becameActive() {
        away = false
        lock?.cameBack()
        update()
        if let lock, lock.isLocked { Task { await lock.askIfDue() } }
    }

    private func watch(_ current: AppLock) {
        withObservationTracking {
            _ = current.isLocked
        } onChange: { [weak self, weak current] in
            Task { @MainActor in
                guard let self, let current, self.lock === current else { return }
                self.update()
                self.watch(current)
            }
        }
    }

    private func update() {
        guard let lock, let scene = window?.windowScene, away || lock.isLocked else { hide(); return }
        // The app switcher only needs an opaque still. Keep the keyboard's key window and
        // avoid laying out the entire SwiftUI lock screen during the background transition.
        if away && !lock.isLocked {
            if snapshot?.windowScene !== scene {
                let still = UIWindow(windowScene: scene)
                still.windowLevel = .alert + 1
                still.backgroundColor = .systemBackground
                let mark = UIImageView(image: UIImage(named: "IoLaunch"))
                mark.frame = still.bounds
                mark.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                mark.contentMode = .center
                still.addSubview(mark)
                snapshot = still
            }
            snapshot?.isHidden = false
            hideLock()
            return
        }
        window?.endEditing(true)
        guard cover?.isHidden != false || cover?.windowScene !== scene else { return }
        let kept = cover.flatMap { $0.windowScene === scene ? $0 : nil }
        let shield = kept ?? makeCover(for: lock, in: scene)
        cover = shield
        shield.makeKeyAndVisible()
        // Drawn before the system takes its picture of the app.
        shield.layoutIfNeeded()
        snapshot?.isHidden = true
    }

    private func makeCover(for lock: AppLock, in scene: UIWindowScene) -> UIWindow {
        let shield = UIWindow(windowScene: scene)
        shield.windowLevel = .alert + 1
        let host = UIHostingController(rootView: AppLockCover(lock: lock).appPreferences())
        host.view.accessibilityViewIsModal = true
        shield.rootViewController = host
        return shield
    }

    private func hide() {
        snapshot?.isHidden = true
        hideLock()
    }

    private func hideLock() {
        guard cover?.isHidden == false else { return }
        cover?.isHidden = true
        window?.makeKey()
    }
}
