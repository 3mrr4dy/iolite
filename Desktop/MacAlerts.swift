/**
 * The desktop app's notifications and Dock badge, for the page it shows
 * (Web/src/model/notifications/mac.ts). The page decides what to say, by your choices in Settings ›
 * Notifications and each chat's level; this only shows it, lists it and takes it down.
 *
 * Never asks to notify by itself: only `request`, which the page sends when you choose Turn On
 * Notifications. Nothing here is logged or saved: a notification carries only the text the page
 * already cut to your preview choice, and which chat it opens.
 */
import AppKit
import UserNotifications

@MainActor
final class MacAlerts: NSObject, UNUserNotificationCenterDelegate {
    typealias Reply = (Any?, String?) -> Void

    private struct Target {
        let gateway: String
        let chat: String
    }

    private let open: (_ gateway: String, _ chat: String) -> Void
    /// `nil` outside an app bundle, where asking for the center raises an exception.
    private let center: UNUserNotificationCenter?
    /// macOS refused to ask at all, as it can for an ad hoc signed app: say so until the next launch.
    private var isRefused = false
    /// The page listens for `open` once it has said `ready`; a click that launched the app waits for that.
    private var isPageReady = false
    private var waiting: Target?

    /// Create it before the app finishes launching, or a click that launched the app is missed.
    init(open: @escaping (_ gateway: String, _ chat: String) -> Void) {
        self.open = open
        let isApp = Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
        center = isApp ? UNUserNotificationCenter.current() : nil
        super.init()
        center?.delegate = self
    }

    /// Call when the page's web view goes away or loads again, so a click waits for the new page.
    func pageLeft() {
        isPageReady = false
    }

    // MARK: - What the page asks

    /// One message from the trusted page. `reply` is called exactly once.
    func receive(_ payload: Any, reply: @escaping Reply) {
        guard let message = payload as? [String: Any], let type = message["type"] as? String else {
            return reply(nil, "Not an alerts message.")
        }
        switch type {
        case "ready":
            isPageReady = true
            reply(true, nil)
            if let target = waiting {
                waiting = nil
                open(target.gateway, target.chat)
            }
        case "badge":
            guard let count = message["count"] as? Int, count >= 0 else { return reply(nil, "Not a count.") }
            NSApplication.shared.dockTile.badgeLabel = count == 0 ? nil : count > 999 ? "999+" : String(count)
            reply(true, nil)
        case "permission":
            permission(reply)
        case "request":
            request(reply)
        case "show":
            show(message, reply)
        case "shown":
            shown(reply)
        case "close":
            let ids = message["ids"] as? [String] ?? []
            center?.removeDeliveredNotifications(withIdentifiers: ids)
            center?.removePendingNotificationRequests(withIdentifiers: ids)
            reply(true, nil)
        default:
            reply(nil, "Unknown alerts message.")
        }
    }

    /// Answers `granted`, `denied`, `default` or `unsupported`, as the web's `Notification.permission` says it.
    private func permission(_ reply: @escaping Reply) {
        guard let center else { return reply("unsupported", nil) }
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async {
                switch status {
                case .authorized, .provisional: reply("granted", nil)
                case .denied: reply("denied", nil)
                case .notDetermined: reply(self.isRefused ? "unsupported" : "default", nil)
                default: reply("unsupported", nil)
                }
            }
        }
    }

    private func request(_ reply: @escaping Reply) {
        guard let center else { return reply("unsupported", nil) }
        // The badge too: once macOS knows an app's notifications, its Badges switch covers the Dock tile.
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            let refused = !granted && error != nil
            DispatchQueue.main.async {
                self.isRefused = refused
                self.permission(reply)
            }
        }
    }

    private func show(_ message: [String: Any], _ reply: @escaping Reply) {
        guard let center else { return reply(false, nil) }
        guard let id = message["id"] as? String, !id.isEmpty, id.count <= 1_000,
              let title = message["title"] as? String, let body = message["body"] as? String
        else { return reply(nil, "Not a notification.") }
        let content = UNMutableNotificationContent()
        content.title = String(title.prefix(200))
        content.body = String(body.prefix(600))
        content.sound = message["silent"] as? Bool == false ? .default : nil
        var info: [String: String] = [:]
        for key in ["gateway", "chat", "kind", "alertId"] {
            if let value = message[key] as? String, value.count <= 1_000 { info[key] = value }
        }
        content.userInfo = info
        content.threadIdentifier = id
        // The same ID replaces a chat's last notification. Without permission this only fails.
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
            let added = error == nil
            DispatchQueue.main.async { reply(added, nil) }
        }
    }

    /// Which notifications are showing, without what they say.
    private func shown(_ reply: @escaping Reply) {
        guard let center else { return reply([[String: String]](), nil) }
        center.getDeliveredNotifications { notifications in
            let list = notifications.map { notification -> [String: String] in
                var item = notification.request.content.userInfo as? [String: String] ?? [:]
                item["id"] = notification.request.identifier
                return item
            }
            DispatchQueue.main.async { reply(list, nil) }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// The page asks only for what it doesn't show itself, so it shows even while the app is in front.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let gateway = info["gateway"] as? String ?? ""
        let chat = info["chat"] as? String ?? ""
        let isClick = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        DispatchQueue.main.async {
            if isClick { self.clicked(gateway: gateway, chat: chat) }
            completionHandler()
        }
    }

    private func clicked(gateway: String, chat: String) {
        NSApplication.shared.activate()
        guard !gateway.isEmpty, !chat.isEmpty else { return }
        if isPageReady {
            open(gateway, chat)
        } else {
            waiting = Target(gateway: gateway, chat: chat)
        }
    }
}
