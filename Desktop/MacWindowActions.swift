import AppKit
import ApplicationServices
import CryptoKit

/// The paired account helper targets the foreground or the exact PID selected by local policy.
enum MacWindowActions {
    /// Raw values are sent to the caller. Only `runFailed` can follow a change.
    enum Failure: String, Error {
        case foreground = "foreground_required"
        case invalid = "invalid_request"
        case denied = "policy_denied"
        case permission = "accessibility_required"
        case window = "window_unavailable"
        case capture = "screen_recording_required"
        case stale = "stale_reference"
        case runFailed = "run_failed"

        var message: String {
            switch self {
            case .foreground: "This control needs the foreground. Nothing was changed."
            case .invalid: "This isn’t a valid window request, or the control doesn’t support it. Nothing was changed."
            case .denied: "This app can’t be controlled from a chat. Nothing was changed."
            case .permission: "Accessibility permission is off for this app. Nothing was changed."
            case .capture: "Allow Screen Recording in Mac Access to share the front window."
            case .window: "The app has no readable window in front. Nothing was changed."
            case .stale: "The window changed since it was read. Read it again. Nothing was changed."
            case .runFailed: "The app didn’t confirm the action. It may have happened, so check before trying again."
            }
        }
    }

    #if PUBLIC_IOLITE
    static let ownApp = "app.iolite.desktop"
    #else
    static let ownApp = "dev.usualbot.local.UsualBot"
    #endif
    static func isDraft(_ args: [String]) -> Bool {
        args.count == 4 && args[0] == "set_text" && args[1] == ownApp
            && matches(args[2], #"\Adraft_[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\z"#)
    }

    static let textLimit = 2048
    static let outputLimit = 16 * 1024

    static func valid(_ arguments: [String]) -> Bool {
        guard arguments.count > 1, matches(arguments[1], MacWindowPolicy.identifierPattern) else { return false }
        switch arguments[0] {
        case "inspect":
            return arguments.count == 2 || arguments.count == 3 && MacWindowTree.validFocus(arguments[2])
        case "press": return arguments.count == 3 && validReference(arguments[2])
        case "press_sequence": return MacPressSequence.valid(arguments)
        case "set_text":
            return arguments.count == 4 && (validReference(arguments[2]) || isDraft(arguments))
                && (1...textLimit).contains(arguments[3].utf8.count)
                && !arguments[3].unicodeScalars.contains(where: MacTaskText.unsuitable)
                && !MacTaskText.hasCredential(arguments[3])
        default: return WindowInput.valid(arguments)
        }
    }

    /// Blocks while the app answers, so call it off the main thread. `shouldStop` ends a
    /// `press_sequence` before its next press.
    static func run(
        _ arguments: [String], targetPID: pid_t? = nil, background: Bool = false, shouldStop: @escaping () -> Bool = { false }
    ) throws -> String {
        guard valid(arguments) else { throw Failure.invalid }
        guard MacWindowPolicy.permits(arguments) else { throw Failure.denied }
        guard AXIsProcessTrusted() else { throw Failure.permission }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 2)
        // Ask each process itself: NSWorkspace's idea of the front app needs a running main loop.
        guard !background || targetPID != nil else { throw Failure.invalid }
        let targets = NSRunningApplication.runningApplications(withBundleIdentifier: arguments[1])
            .filter { !$0.isTerminated && (targetPID == nil || $0.processIdentifier == targetPID) }
            .map { Target(pid: $0.processIdentifier, background: background) }
            .filter { $0.eligible }
        guard targets.count == 1 else { throw Failure.window }
        return try perform(arguments, on: targets[0], shouldStop: shouldStop)
    }

    /// Resolve the same window the owner was asked about. A change of window
    /// while the card was open must not activate a different document.
    static func checkedWindow(_ app: AXUIElement, target: Target, reference: String) throws -> AXUIElement {
        guard let window = MacWindowTree.frontWindow(app),
            WindowInput(target, window)?.reference == reference
        else { throw Failure.stale }
        return window
    }

    /// Bring forward only the running target. No input is posted here.
    static func bringForward(_ pid: pid_t, bundle: String, window: String) throws -> Bool {
        guard bundle != ownApp, let running = NSRunningApplication(processIdentifier: pid),
            !running.isTerminated, running.bundleIdentifier == bundle
        else { throw Failure.window }
        guard AXIsProcessTrusted() else {
            if !window.isEmpty { throw Failure.permission }
            return false
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
        let target = Target(pid: pid)
        let approved = window.isEmpty ? nil : try checkedWindow(app, target: target, reference: window)
        if app.value(kAXHiddenAttribute) as? Bool == true {
            AXUIElementSetAttributeValue(app, kAXHiddenAttribute as CFString, kCFBooleanFalse)
        }
        if target.isFront() { return true }
        // Some apps accept AXFrontmost without actually raising a window.
        // Give activation a chance to settle before raising the inspected one.
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        for step in 0..<15 {
            if target.isFront() { return true }
            if step == 5, let approved {
                let current = try checkedWindow(app, target: target, reference: window)
                guard CFEqual(current, approved), !running.isTerminated else { throw Failure.stale }
                AXUIElementPerformAction(approved, kAXRaiseAction as CFString)
                AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
            usleep(40_000)
        }
        return false
    }

    struct Target {
        let pid: pid_t
        let browserPID: pid_t?
        let background: Bool
        var isFront: () -> Bool
        var eligible: Bool {
            if !background { return isFront() }
            return NSRunningApplication(processIdentifier: pid)?.isTerminated == false
        }

        init(pid: pid_t, background: Bool = false) {
            self.background = background
            self.pid = pid
            browserPID = WebAppHost.process(for: pid)
            isFront = { AXUIElementCreateApplication(pid).value(kAXFrontmostAttribute) as? Bool == true }
        }
    }

    /// `run` without the permission and app checks. The tests call it on their own window.
    static func perform(
        _ arguments: [String], on target: Target, shouldStop: @escaping () -> Bool = { false }
    ) throws -> String {
        if arguments[0] == "press_sequence" {
            guard let labels = MacPressSequence.labels(in: arguments[3]) else { throw Failure.invalid }
            return try MacPressSequence(app: arguments[1], labels: labels, target: target, shouldStop: shouldStop)
                .run(window: arguments[2])
        }
        let onControl = arguments[0] == "press" || arguments[0] == "set_text"
        let tree = onControl
            ? try MacWindowTree.holding(arguments[2], target: target) : try MacWindowTree(target: target)
        let input = WindowInput(target, tree.window)
        if WindowInput.operations.contains(arguments[0]) {
            guard let input else { throw Failure.window }
            if target.background && !["screenshot", "read_screen"].contains(arguments[0]) {
                return try tree.backgroundAction(arguments, input: input)
            }
            return try input.perform(arguments, privateRects: tree.privateRects)
        }
        if arguments[0] == "inspect" {
            guard target.eligible else { throw Failure.window }
            return inspection(
                arguments[1], tree: tree, limit: outputLimit - 160, focus: arguments.count == 3 ? arguments[2] : nil)
        }
        guard let control = tree.control(arguments[2]) else { throw Failure.stale }
        guard control.editable == (arguments[0] == "set_text") else { throw Failure.invalid }
        // Reading takes a moment. Check again just before the only step that changes anything.
        guard target.eligible else { throw Failure.window }
        guard tree.isCurrent(control) else { throw Failure.stale }
        AXUIElementSetMessagingTimeout(control.element, 5)
        if arguments[0] == "press" {
            guard AXUIElementPerformAction(control.element, kAXPressAction as CFString) == .success else {
                throw Failure.runFailed
            }
            return "The app accepted the press on \(control.name). Read the window again to see the result."
        }
        let text = arguments[3]
        guard AXUIElementSetAttributeValue(control.element, kAXValueAttribute as CFString, text as CFString) == .success
        else { throw Failure.runFailed }
        for attempt in 0..<10 {
            if attempt > 0 { usleep(100_000) }
            if control.element.value(kAXValueAttribute) as? String == text {
                return "Replaced the text in \(control.name). Read the window again before the next action."
            }
        }
        throw Failure.runFailed
    }

    static func inspection(_ app: String, tree: MacWindowTree, limit: Int, focus: String? = nil) -> String {
        let mode = tree.target.background ? " (background, use press or set_text)" : ""
        let window = WindowInput(tree.target, tree.window)?.description ?? ""
        return "App: \(app)\(mode)\n" + window + (focus.map { tree.report(focus: $0, limit: limit) } ?? tree.report(limit: limit))
    }

    private static func validReference(_ text: String) -> Bool { matches(text, #"\Aax_[0-9a-f]{16}\z"#) }

    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}

/// Apps and controls that stay out of reach, whatever the person approved.
enum MacWindowPolicy {
    static let identifierPattern =
        #"\A(?=.{3,155}\z)[A-Za-z0-9][A-Za-z0-9-]*(?:\.[A-Za-z0-9][A-Za-z0-9-]*)+\z"#

    /// Exclude authentication surfaces and secret stores. An ordinary front window
    /// uses the account decision regardless of the app's category.
    private static let apps = [
        "com.apple.securityagent", "com.apple.loginwindow", "com.apple.localauthentication", "com.apple.coreauthui",
        "com.apple.coreautha", "com.apple.authorizationhost", "com.apple.usernotificationcenter",
        "com.apple.installer", "com.apple.screensaver",
        "com.apple.passwords", "com.apple.keychainaccess", "com.1password", "com.agilebits", "com.bitwarden",
        "com.lastpass", "com.dashlane", "com.callpod", "org.keepassxc", "com.keepassium", "me.proton.pass",
        "in.sinew", "com.nordpass", "com.strongbox", "com.markmcguill.strongbox", "com.yubico",
        // A chat must not press the buttons that approve its own requests.
        "dev.usualbot",
    ]

    /// The chat can read its own visible window. It cannot operate its own settings or approvals.
    static func permits(_ arguments: [String]) -> Bool {
        guard arguments.count >= 2 else { return false }
        if arguments[1] == MacWindowActions.ownApp { return arguments[0] == "inspect" }
        return !refused(arguments[1])
    }

    static func refused(_ identifier: String, helper: String? = Bundle.main.bundleIdentifier) -> Bool {
        let name = identifier.lowercased()
        var refused = apps
        if let helper = helper?.lowercased() {
            let suffix = ".usercommands"
            refused.append(helper.hasSuffix(suffix) ? String(helper.dropLast(suffix.count)) : helper)
        }
        return refused.contains { name == $0 || name.hasPrefix($0 + ".") || name.hasPrefix($0 + "-") }
    }

    private static let secret =
        #"(?i)pass ?(?:word|code|phrase|wd|key)|\b(?:otp|2fa|mfa|cvv2?|cvc|ssn|secrets?|tokens?|credentials?)\b"#
        + #"|one.?time code|(?:verification|security|auth\w*|recovery|backup|login) (?:code|key|phrase)|seed phrase"#
        + #"|(?:api|access|private|secret|encryption|licen[cs]e) ?key|(?:card|account|social security) number"#
        + #"|كلمة (?:ال)?(?:مرور|سر)|رمز (?:ال)?(?:تحقق|مرور|دخول)|الرقم السري|رقم البطاقة"#

    /// Identifiers such as `userPassword` or `api_key` are split into words first.
    static func isPrivate(_ label: String, field: Bool) -> Bool {
        let words = label.replacingOccurrences(of: #"([a-z])([A-Z])"#, with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: #"[_\-./]+"#, with: " ", options: .regularExpression)
        return MacWindowActions.matches(words, secret)
            // “Pin” is also an ordinary button, and an editor calls its shell “Terminal 1”.
            || field && MacWindowActions.matches(words, #"(?i)\bpin\b|\A\s*terminal\b"#)
    }

    static func hidesText(_ text: String) -> Bool {
        MacTaskText.hasCredential(text)
            || MacWindowActions.matches(text, #"(?:\A|\s)[A-Za-z0-9+/_-]{60,}={0,2}(?:\s|\z)"#)
    }

    /// Safari draws pages in another process. Any other process inside a window may be a
    /// macOS authorization or file access panel.
    static func allowsContent(from pid: pid_t) -> Bool {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        let path = String(cString: buffer)
        return path.hasPrefix("/System/") && path.contains("/com.apple.WebKit.WebContent")
    }
}
