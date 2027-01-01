import CryptoKit
import Foundation

/// Only native controls can change these grants. Neither a request nor its reason
/// can select a folder, a pairing or an approval policy.
@MainActor
final class MacPolicy: ObservableObject {
    enum Decision: String, Codable, CaseIterable {
        case ask = "Ask every time", allow = "Always allow", deny = "Never allow"
    }

    enum Kind: String, CaseIterable {
        case system = "System information"
        case read = "Read & search files"
        case write = "Create & replace files"
        case command = "Run commands"
        case application = "Open & check apps"
        case window = "Control app windows"
        var needsFolder: Bool { self == .read || self == .write || self == .command }
    }

    enum ComputerUse: String, Codable, CaseIterable {
        case off, foreground, background
    }

    // A task is one attended request across all its tool calls. The gateway issues a
    // fresh, unguessable scope on the next turn. No task token is written to defaults.
    private var foregroundTasks: [String] = []

    func allowsForeground(_ app: String, scope: String?) -> Bool {
        guard background else { return false }
        return settings.appRules["foreground " + app] == .allow || scope.map(foregroundTasks.contains) == true
    }

    func allowForegroundForTask(_ scope: String) {
        guard background, !foregroundTasks.contains(scope) else { return }
        foregroundTasks.append(scope)
        if foregroundTasks.count > 128 { foregroundTasks.removeFirst() }
    }

    func rememberForeground(_ app: String) {
        guard background, MacApplications.valid(["activate", app]) else { return }
        settings.appRules["foreground " + app] = .allow
        save()
    }

    var background: Bool { userAccount && settings.computerUse == .background }

    struct Settings: Codable {
        // Optional storage keeps pre-mode account grants decodable on upgrade.
        fileprivate var savedComputerUse: ComputerUse?
        var computerUse: ComputerUse {
            get { savedComputerUse ?? .foreground }
            set { savedComputerUse = newValue }
        }
        var device = Decision.ask
        var reviewChanges = true
        var preview = false
        var overrides: [String: Decision] = [:]
        var exceptions: [String: Decision] = [:]
        var appRules: [String: Decision] = [:]
        var bookmark: Data?
        var folderID: String?
    }

    private let defaults: UserDefaults?
    private let key: String
    // Account permissions are separate from remembered project approvals.
    private var projectSettings: Settings?
    var userAccount: Bool { projectSettings != nil }
    @Published private(set) var settings: Settings
    @Published private(set) var folder: URL?
    @Published private(set) var warning: String?
    private var scoped: URL?
    var onChange: (() -> Void)?

    init(pair: String = "", defaults: UserDefaults? = nil) {
        self.defaults = defaults
        key = "MacAccess.v1." + Self.digest([pair])
        settings =
            defaults?.data(forKey: key).flatMap {
                try? PropertyListDecoder().decode(Settings.self, from: $0)
            } ?? Settings()
        restoreFolder()
        if let data = defaults?.data(forKey: key + ".account"),
            let account = try? PropertyListDecoder().decode(Settings.self, from: data)
        {
            projectSettings = settings
            settings = account
        }
    }

    private func restoreFolder() {
        guard let data = settings.bookmark else { return }
        var stale = false
        if let url = try? URL(
            resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
            relativeTo: nil, bookmarkDataIsStale: &stale),
            !stale, url.startAccessingSecurityScopedResource()
        {
            if let safe = Self.projectFolder(url), let id = Self.identity(safe), id == settings.folderID {
                folder = safe
                scoped = url
                return
            }
            url.stopAccessingSecurityScopedResource()
        }
        forget()
        warning = "The saved folder is unavailable. Choose it again to restore access."
    }

    deinit { scoped?.stopAccessingSecurityScopedResource() }

    private static func digest(_ fields: [String]) -> String {
        SHA256.hash(data: Data(fields.joined(separator: "\0").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func identity(_ url: URL) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return digest([
            url.path, String(info.st_dev), String(info.st_ino), String(info.st_birthtimespec.tv_sec),
            String(info.st_birthtimespec.tv_nsec),
        ])
    }

    private static func projectFolder(_ url: URL) -> URL? {
        #if MAC_TASK_CHECKS
            // The signed checks app only has write access inside its private temp directory.
            if let root = MacCommand.realPath(FileManager.default.temporaryDirectory.path),
                url.deletingLastPathComponent().path == root, UUID(uuidString: url.lastPathComponent) != nil
            {
                return url
            }
        #endif
        return MacCommand.workspace(url)
    }

    var verifiedFolder: URL? {
        guard let folder, let id = settings.folderID, Self.identity(folder) == id,
            Self.projectFolder(folder)?.path == folder.path
        else { return nil }
        return folder
    }

    private func save() {
        if let data = try? PropertyListEncoder().encode(settings) {
            defaults?.set(data, forKey: userAccount ? key + ".account" : key)
        }
    }

    /// The local account choice lasts until it is turned off on this Mac.
    func useAccount(_ decision: Decision) {
        guard !userAccount, decision != .deny else { return }
        foregroundTasks.removeAll()
        onChange?()
        projectSettings = settings
        settings = Settings(device: decision, reviewChanges: false)
        save()
    }

    func useProject() {
        guard let saved = projectSettings else { return }
        foregroundTasks.removeAll()
        onChange?()
        defaults?.removeObject(forKey: key + ".account")
        projectSettings = nil
        settings = saved
    }

    func reset() {
        useProject()
        forget()
        change { $0 = Settings() }
    }

    func change(_ update: (inout Settings) -> Void) {
        foregroundTasks.removeAll()
        onChange?()
        update(&settings)
        save()
    }

    func forget() {
        guard !userAccount else { return }
        foregroundTasks.removeAll()
        onChange?()
        scoped?.stopAccessingSecurityScopedResource()
        scoped = nil
        folder = nil
        warning = nil
        settings.folderID = nil
        settings.bookmark = nil
        settings.exceptions.removeAll()
        for kind in Kind.allCases where kind.needsFolder { settings.overrides.removeValue(forKey: kind.rawValue) }
        save()
    }

    @discardableResult
    func select(_ url: URL, remember: Bool = false, duringRequest: Bool = false) -> Bool {
        guard !userAccount else { return false }
        guard let safe = Self.projectFolder(url), let id = Self.identity(safe) else {
            warning = "Choose a project folder. Home, disk roots, hidden and system folders are unavailable."
            return false
        }
        if !duringRequest { onChange?() }
        if settings.folderID != id {
            settings.exceptions.removeAll()
            for kind in Kind.allCases where kind.needsFolder { settings.overrides.removeValue(forKey: kind.rawValue) }
        }
        scoped?.stopAccessingSecurityScopedResource()
        scoped = nil
        folder = safe
        settings.folderID = id
        settings.bookmark =
            remember
            ? try? url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil, relativeTo: nil) : nil
        warning = remember && settings.bookmark == nil ? "This folder is available for this session only." : nil
        save()
        return true
    }

    func commandKey(_ command: MacCommand, tool: String, directory: String? = nil) -> String? {
        if userAccount {
            guard let directory else { return nil }
            return Self.digest(["account", directory, tool, String(command.timeout)] + command.arguments)
        }
        guard verifiedFolder != nil, let id = settings.folderID else { return nil }
        return Self.digest([id, tool, String(command.timeout)] + command.arguments)
    }

    func remember(_ decision: Decision, for key: String) {
        settings.exceptions[key] = decision
        save()
    }

    func rememberApp(_ decision: Decision, arguments: [String]) {
        guard MacApplications.valid(arguments) || (userAccount && MacWindowActions.valid(arguments)) else { return }
        // Never persist control references or field contents.
        settings.appRules[arguments.prefix(2).joined(separator: " ")] = decision
        save()
    }

    func decision(_ kind: Kind, commandKey: String? = nil, application: [String]? = nil) -> Decision {
        if settings.computerUse == .off && (kind == .window || kind == .application && application?.first != "status") {
            return .deny
        }
        let custom = settings.overrides[kind.rawValue]
        if settings.device == .deny || custom == .deny { return .deny }
        if kind == .command, let commandKey, let exact = settings.exceptions[commandKey] { return exact }
        // Reject unavailable targets before showing a sheet, even for an old saved grant.
        if kind == .window {
            guard userAccount, let application, MacWindowPolicy.permits(application) || MacWindowActions.isDraft(application)
            else { return .deny }
            if application.first == "press_sequence" {
                // A sequence reads and presses. A per-app rule for either operation
                // still applies, even if the device default is Allow.
                let decisions = ["inspect", "press"].map { action in
                    decision(.window, application: [action, application[1]])
                }
                if decisions.contains(.deny) { return .deny }
                return decisions.contains(.ask) ? .ask : .allow
            }
            if application.first == "read_screen",
                settings.appRules["screenshot " + application[1]] == .deny
                    || settings.appRules["inspect " + application[1]] == .deny { return .deny }
        }
        if (kind == .application || kind == .window), let application,
            let exact = settings.appRules[application.prefix(2).joined(separator: " ")]
        {
            return exact
        }
        if let custom { return custom }
        let editsWindow = kind == .window && application?.first != "inspect"
        if settings.reviewChanges && (kind == .write || kind == .command || kind == .application || editsWindow) {
            return .ask
        }
        return settings.device
    }
}
