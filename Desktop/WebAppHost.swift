import AppKit
import Security

/// A Chromium-installed app owns a native window, but the web area under
/// that window belongs to the browser. Never walk the browser's own windows.
enum WebAppHost {
    static func browser(for id: String, info: [String: Any]) -> String? {
        guard let host = info["CrBundleIdentifier"] as? String,
            MacWindowActions.matches(host, MacWindowPolicy.identifierPattern), !MacWindowPolicy.refused(host),
            info["CFBundleExecutable"] as? String == "app_mode_loader",
            let shortcut = info["CrAppModeShortcutID"] as? String,
            shortcut.utf8.count == 32, shortcut.utf8.allSatisfy({ (97...112).contains($0) }),
            id == host + ".app." + shortcut else { return nil }
        return host
    }

    static func process(for pid: pid_t) -> pid_t? {
        guard let app = NSRunningApplication(processIdentifier: pid), let id = app.bundleIdentifier,
            id.contains(".app."), let url = app.bundleURL, let info = Bundle(url: url)?.infoDictionary,
            let host = browser(for: id, info: info), app.executableURL?.lastPathComponent == "app_mode_loader"
        else { return nil }
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: host).filter { !$0.isTerminated }
        // Launch Services resolves local handlers without opening a page. An arbitrary
        // process named in a shortcut's plist isn't an acceptable source of controls.
        guard matches.count == 1, let parent = matches.first, let installed = parent.bundleURL,
            let web = URL(string: "https://example.invalid"),
            NSWorkspace.shared.urlsForApplications(toOpen: web).contains(where: {
                $0.resolvingSymlinksInPath().path == installed.resolvingSymlinksInPath().path
            }) else { return nil }
        let attrs = [kSecGuestAttributePid as String: parent.processIdentifier] as CFDictionary
        var code: SecCode?
        var rule: SecRequirement?
        let requirement = "anchor apple generic and identifier \"\(host)\""
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess, let code,
            SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule,
            SecCodeCheckValidity(code, [], rule) == errSecSuccess else { return nil }
        return parent.processIdentifier
    }
}
