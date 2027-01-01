import AppKit

/// Opens, brings forward or checks one app that the request names by bundle identifier.
/// The caller asks the person first. Nothing here lists apps, reads a window, or passes
/// a document, link or argument to an app.
@MainActor
enum MacApplications {
    enum Operation: String, CaseIterable, Sendable {
        case status, open, activate
    }

    enum Failure: String, Error {
        case invalid = "This isn’t a valid app request. Nothing was opened."
        case notFound = "This app isn’t in an Applications folder on this Mac. Nothing was opened."
        case notFrontmost = "The app is running, but macOS kept another app in front."
        case notRunning = "This app isn’t running. Ask to open it instead."
        case refused = "macOS didn’t open this app."
        case unconfirmed = "macOS hasn’t confirmed that this app opened. Check your Mac before trying again."
    }

    nonisolated static let identifierPattern =
        #"\A(?=.{3,155}\z)[A-Za-z0-9][A-Za-z0-9-]*(?:\.[A-Za-z0-9][A-Za-z0-9-]*)+\z"#

    nonisolated static func valid(_ arguments: [String]) -> Bool {
        arguments.count == 2 && Operation(rawValue: arguments[0]) != nil
            && arguments[1].range(of: identifierPattern, options: .regularExpression) != nil
    }

    /// Resolve a display name *before* policy evaluation. The grant, review and
    /// execution are always bound to the same concrete bundle identifier.
    nonisolated static func validName(_ name: String) -> Bool {
        (1...96).contains(name.utf8.count)
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && name.range(of: #"^[\p{L}\p{M}\p{N}][\p{L}\p{M}\p{N} ._()&+'-]*$"#, options: .regularExpression) != nil
    }

    static func resolve(_ name: String) -> String? {
        guard validName(name) else { return nil }
        var identifiers = Set<String>()
        var running: [String: Set<String>] = [:]
        var installedMatches = Set<String>()
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            guard let id = app.bundleIdentifier,
                app.activationPolicy == .regular || app.bundleURL.map(allowed) == true else { continue }
            if [app.localizedName, app.bundleURL?.deletingPathExtension().lastPathComponent].contains(where: {
                $0?.caseInsensitiveCompare(name) == .orderedSame
            }) {
                identifiers.insert(id)
                let path = app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path ?? ""
                running[id, default: []].insert(path)
            }
        }
        // Only look up the requested file, including the usual Chromium web app locations.
        for folder in folders {
            let root = URL(fileURLWithPath: folder, isDirectory: true)
            let subfolders = (try? FileManager.default.contentsOfDirectory(atPath: folder))?.filter {
                $0.hasSuffix(" Apps.localized") || $0 == "Utilities"
            } ?? []
            for dir in [root] + subfolders.map({ root.appendingPathComponent($0) }) {
                let url = dir.appendingPathComponent(name + ".app")
                if let id = Bundle(url: url)?.bundleIdentifier, allowed(url) {
                    identifiers.insert(id)
                    if running[id] == [url.resolvingSymlinksInPath().standardizedFileURL.path] {
                        installedMatches.insert(id)
                    }
                }
            }
        }
        return select(identifiers, running: Set(running.keys), installedMatches: installedMatches)
    }

    /// Two browsers can install shortcuts with the same name. Only prefer the sole
    /// running match when its exact path is also an eligible installation of that name.
    static func select(_ identifiers: Set<String>, running: Set<String>, installedMatches: Set<String>) -> String? {
        let candidates = identifiers.count == 1 ? identifiers : running
        guard candidates.count == 1, let id = candidates.first, identifiers.contains(id),
              identifiers.count == 1 || installedMatches.contains(id), valid(["status", id]) else { return nil }
        return id
    }

    static func run(_ arguments: [String], background: Bool = false) async throws -> String {
        guard valid(arguments), let operation = Operation(rawValue: arguments[0]) else { throw Failure.invalid }
        try Task.checkCancellation()
        let identifier = arguments[1]
        let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .filter { !$0.isTerminated && ($0.activationPolicy == .regular || $0.bundleURL.map(allowed) == true) }
        if !background, operation != .status, candidates.count > 1 { throw Failure.notFrontmost }
        let running = candidates.first
        if background, operation != .status {
            if running == nil {
                guard operation == .open else { throw Failure.notRunning }
                guard let url = installed(identifier) else { throw Failure.notFound }
                try await launch(url, identifier, activate: false)
            }
            return identifier + " is running in the background."
        }
        switch operation {
        case .status:
            if let running {
                return identifier + (running.isActive ? " is running and in front." : " is running.")
            }
            return identifier + (installed(identifier) == nil ? " isn’t in an Applications folder." : " isn’t running.")
        case .activate:
            guard let running else { throw Failure.notRunning }
            return try await bringForward(running, identifier)
        case .open:
            if let running { return try await bringForward(running, identifier) }
            guard let url = installed(identifier) else { throw Failure.notFound }
            try await launch(url, identifier)
            return "Opened \(identifier)."
        }
    }

    /// Launch Services also knows apps in Downloads, on disk images and inside other apps.
    /// Those can share an identifier with a real app, so only the usual folders count.
    private static func installed(_ identifier: String) -> URL? {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).first(where: allowed)
    }

    private static func allowed(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        if path == "/System/Library/CoreServices/Finder.app" { return true }
        guard path.hasSuffix(".app"), !path.dropLast(4).contains(".app/") else { return false }
        return folders.contains { path.hasPrefix($0 + "/") }
    }

    private static let folders: [String] = {
        // Safari lives on the Preboot volume, and Launch Services returns that path.
        var folders = [
            "/Applications", "/System/Applications", "/System/Cryptexes/App/System/Applications",
            "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
        ]
        // In the sandbox, NSHomeDirectory is the app's own container.
        if let home = getpwuid(getuid())?.pointee.pw_dir { folders.append(String(cString: home) + "/Applications") }
        #if MAC_APPLICATION_CHECKS
            folders = [MacApplicationsChecks.folder]
        #endif
        return folders
    }()

    /// Activation uses the exact running process. Do not use an installed copy
    /// with the same identifier, or search for an application outside Applications.
    private static func activationURL(_ app: NSRunningApplication, _ identifier: String) -> URL? {
        guard !app.isTerminated, app.bundleIdentifier == identifier,
            let url = app.bundleURL, url.isFileURL, url.pathExtension == "app"
        else { return nil }
        if allowed(url) { return url }
        guard app.activationPolicy == .regular, app.isFinishedLaunching,
            let executable = app.executableURL, executable.isFileURL,
            executable.deletingLastPathComponent().standardizedFileURL.path
                == url.appendingPathComponent("Contents/MacOS").standardizedFileURL.path,
            !url.standardizedFileURL.path.contains(".app/")
        else { return nil }
        return url
    }

    static func bringForward(_ app: NSRunningApplication, _ identifier: String) async throws -> String {
        try Task.checkCancellation()
        guard !app.isTerminated, app.bundleIdentifier == identifier else { throw Failure.notRunning }
        if app.isActive { return "\(identifier) is in front." }
        // An inline card (including on another device) doesn't make iolite
        // active. Yielding from the background cannot transfer that focus.
        let shim = app.executableURL?.lastPathComponent == "app_mode_loader"
        if shim || !NSApp.isActive {
            guard let url = activationURL(app, identifier) else { throw Failure.notFrontmost }
            try await launch(url, identifier, existing: app)
        } else {
            try Task.checkCancellation()
            guard !app.isTerminated else { throw Failure.notRunning }
            NSApp.yieldActivation(to: app)
            _ = app.activate(from: .current)
        }
        for _ in 0..<20 {
            if app.isActive { return "\(identifier) is in front." }
            if app.isTerminated { throw Failure.notRunning }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure.notFrontmost
    }

    private static func launch(
        _ url: URL, _ identifier: String, activate: Bool = true, existing: NSRunningApplication? = nil
    ) async throws {
        let options = NSWorkspace.OpenConfiguration()
        options.addsToRecentItems = false
        options.activates = activate
        // macOS may hold the launch behind its own warning, so stop waiting after a while.
        // Neither the limit nor a cancelled request can take back a launch.
        let reply = Reply()
        if let existing {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .filter { !$0.isTerminated }
            guard running.count == 1, running.first == existing, activationURL(existing, identifier) == url
            else { throw Failure.notRunning }
            options.createsNewApplicationInstance = false
            options.allowsRunningApplicationSubstitution = false
            options.promptsUserIfNeeded = false
        }
        try Task.checkCancellation()
        NSWorkspace.shared.openApplication(at: url, configuration: options) { app, _ in
            let opened = app?.bundleIdentifier == identifier && (existing == nil || app == existing)
            Task { @MainActor in reply.opened = opened }
        }
        for _ in 0..<150 {
            if let opened = reply.opened {
                guard opened else { throw Failure.refused }
                return
            }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { throw Failure.unconfirmed }
        }
        throw Failure.unconfirmed
    }

    @MainActor private final class Reply {
        var opened: Bool?
    }
}
