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

    static let ownApp = "dev.usualbot.local.UsualBot"
    static func isDraft(_ args: [String]) -> Bool {
        args.count == 4 && args[0] == "set_text" && args[1] == ownApp
            && matches(args[2], #"\Adraft_[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\z"#)
    }

    static let textLimit = 2048
    static let outputLimit = 16 * 1024

    static func valid(_ arguments: [String]) -> Bool {
        guard arguments.count > 1, matches(arguments[1], MacWindowPolicy.identifierPattern) else { return false }
        switch arguments[0] {
        case "inspect": return arguments.count == 2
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
        _ arguments: [String], backgroundPID: pid_t = 0, shouldStop: @escaping () -> Bool = { false }
    ) throws -> String {
        guard valid(arguments) else { throw Failure.invalid }
        guard MacWindowPolicy.permits(arguments) else { throw Failure.denied }
        guard AXIsProcessTrusted() else { throw Failure.permission }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 2)
        // Ask each process itself: NSWorkspace's idea of the front app needs a running main loop.
        let targets = NSRunningApplication.runningApplications(withBundleIdentifier: arguments[1])
            .filter { !$0.isTerminated && (backgroundPID == 0 || $0.processIdentifier == backgroundPID) }
            .map { Target(pid: $0.processIdentifier, background: backgroundPID != 0) }
            .filter { $0.eligible }
        guard targets.count == 1 else { throw Failure.window }
        return try perform(arguments, on: targets[0], shouldStop: shouldStop)
    }

    /// Put one running process in front. It sends no input. Accessibility works whichever app is in
    /// front now, unlike `NSRunningApplication.activate`.
    static func bringForward(_ pid: pid_t, bundle: String) -> Bool {
        guard bundle != ownApp, AXIsProcessTrusted(), let running = NSRunningApplication(processIdentifier: pid),
            !running.isTerminated, running.bundleIdentifier == bundle
        else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
        if app.value(kAXHiddenAttribute) as? Bool == true {
            AXUIElementSetAttributeValue(app, kAXHiddenAttribute as CFString, kCFBooleanFalse)
        }
        guard AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success
        else { return false }
        for _ in 0..<20 {
            if app.value(kAXFrontmostAttribute) as? Bool == true { return true }
            usleep(50_000)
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
        let tree = try MacWindowTree(target: target)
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
            return inspection(arguments[1], tree: tree, limit: outputLimit - 160)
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

    static func inspection(_ app: String, tree: MacWindowTree, limit: Int) -> String {
        let mode = tree.target.background ? " (background, use press or set_text)" : ""
        let window = WindowInput(tree.target, tree.window)?.description ?? ""
        return "App: \(app)\(mode)\n" + window + tree.report(limit: limit)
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

/// One bounded reading. Navigation buttons stay addressable while a separate
/// pane streams content. Forms and other actions still require the whole reading.
struct MacWindowTree {
    struct Control {
        let element: AXUIElement
        let name: String
        /// Its own label, as a reading shows it.
        let label: String
        let editable: Bool
        let path: String
        let state: [String]
        let line: Int
        let navigationKey: String?
    }

    private struct Line {
        let depth: Int
        let text: String
        var suffix = ""
    }

    private static let nodeLimit = 2500
    private static let childLimit = 300
    private static let depthLimit = 80
    private static let fields: Set = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]
    private static let buttons: Set = [
        kAXButtonRole, "AXLink", kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole,
        kAXDisclosureTriangleRole, kAXMenuItemRole, kAXCellRole, kAXRowRole, kAXImageRole,
    ]
    /// These have a name of their own, so the text inside only repeats it.
    private static let leaves: Set = [kAXButtonRole, "AXLink", kAXCheckBoxRole, kAXRadioButtonRole]
    /// These move by themselves or while scrolling, and would make every reference stale.
    private static let ignored: Set = [
        kAXProgressIndicatorRole, kAXBusyIndicatorRole, kAXScrollBarRole, kAXValueIndicatorRole, kAXColumnRole,
    ]

    let app: AXUIElement
    let target: MacWindowActions.Target
    private var pid: pid_t { target.pid }
    let window: AXUIElement
    private let windowFrame: CGRect?
    private let deadline = ContinuousClock.now + .seconds(10)
    private var lines: [Line] = []
    private(set) var controls: [Control] = []
    private(set) var privateRects: [CGRect] = []
    /// Labels of every button, link, checkbox and radio button, including those that are off.
    private(set) var pressLabels: [String] = []
    private var record = SHA256()
    private var seen = 0
    private(set) var limited = false
    private(set) var digest = ""

    init(target: MacWindowActions.Target) throws {
        self.target = target
        let pid = target.pid
        app = AXUIElementCreateApplication(pid)
        guard let window = Self.frontWindow(app) else { throw MacWindowActions.Failure.window }
        self.window = window
        windowFrame = WindowInput.frame(window)
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            throw MacWindowActions.Failure.window
        }
        // A process number can be used again, so its start time counts too.
        note(["\(pid)", "\(info.pbi_start_tvsec).\(info.pbi_start_tvusec)"])
        _ = try read(window, path: "0", depth: 0, near: "", ancestors: record, navigation: false)
        digest = Self.hex(record.finalize())
    }

    /// A sheet blocks the window under it, so only the sheet counts.
    private static func frontWindow(_ app: AXUIElement) -> AXUIElement? {
        guard
            var window = app.element(kAXFocusedWindowAttribute) ?? app.element(kAXMainWindowAttribute),
            window.value(kAXMinimizedAttribute) as? Bool != true
        else { return nil }
        for _ in 0..<4 {
            let sheet = window.elements(kAXChildrenAttribute, limit: childLimit)
                .last { $0.value(kAXRoleAttribute) as? String == kAXSheetRole }
            guard let sheet else { break }
            window = sheet
        }
        return window
    }

    func control(_ reference: String) -> Control? { controls.first { self.reference($0) == reference } }

    func isCurrent(_ control: Control) -> Bool {
        guard let front = Self.frontWindow(app), CFEqual(front, window) else { return false }
        return Node(control.element).map { $0.state(value: $0.readValue()) } == control.state
    }

    func report(limit: Int) -> String {
        var lines = lines
        for control in controls { lines[control.line].suffix = " [\(reference(control))]" }
        var output = ""
        for line in lines {
            let text = String(repeating: "  ", count: min(line.depth, 12)) + line.text + line.suffix + "\n"
            guard output.utf8.count + text.utf8.count <= limit else {
                return output + "[More of the window was left out.]"
            }
            output += text
        }
        return limited ? output + "[More of the window was left out.]" : output
    }

    private func reference(_ control: Control) -> String {
        "ax_" + Self.hex(SHA256.hash(data: Data(((control.navigationKey ?? digest) + "/" + control.path).utf8))).prefix(16)
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Lengths keep two different lists from reading the same.
    private mutating func note(_ values: [String]) { Self.append(values, to: &record) }

    private static func append(_ values: [String], to record: inout SHA256) {
        for value in values { record.update(data: Data("\(value.utf8.count):\(value)".utf8)) }
        record.update(data: Data("\n".utf8))
    }

    private mutating func show(_ depth: Int, _ text: String) { lines.append(Line(depth: depth, text: text)) }

    /// `near` is the label just before this element. Returns the text that labels what follows it.
    private mutating func read(
        _ element: AXUIElement, path: String, depth: Int, near: String, ancestors: SHA256, navigation: Bool
    ) throws -> String {
        guard ContinuousClock.now < deadline else { throw MacWindowActions.Failure.window }
        guard seen < Self.nodeLimit, depth < Self.depthLimit else {
            limited = true
            return ""
        }
        seen += 1
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success,
            owner == pid || owner == target.browserPID || MacWindowPolicy.allowsContent(from: owner)
        else {
            note([path, "other process"])
            show(depth, "[Content from another process was left out.]")
            return ""
        }
        guard let node = Node(element) else {
            note([path, "unreadable"])
            return ""
        }
        if Self.ignored.contains(node.role) { return "" }
        let field = Self.fields.contains(node.role)
        let button = Self.buttons.contains(node.role)
        let label = node.label
        if Self.leaves.contains(node.role) { pressLabels.append(Self.plain(label)) }
        if node.secure || node.terminal
            || (field || button) && node.names.contains(where: { MacWindowPolicy.isPrivate($0, field: field) })
            || (field || node.role == kAXStaticTextRole) && near.count <= 60
                && MacWindowPolicy.isPrivate(near, field: true)
        {
            if field || node.secure {
                privateRects.append(WindowInput.frame(element) ?? .infinite)
            }
            // Its value is never requested.
            note([path, "private"])
            show(depth, "[A private control was left out.]")
            return ""
        }

        let value = node.readValue()
        let state = node.state(value: value)
        note([path] + state)
        if node.role == kAXStaticTextRole {
            let text = value.isEmpty ? label : value
            if !text.isEmpty { show(depth, "text " + Self.quoted(text)) }
            return text
        }

        // Include the window, path and named ancestors. Do not bind a web
        // button to progress values or dynamic descriptions of container nodes.
        var branch = ancestors
        let identity = target.browserPID != nil && node.role == kAXGroupRole
            ? [node.role, node.subrole, label] : state
        Self.append([path, String(owner)] + identity, to: &branch)
        let inNavigation = navigation || node.navigationRegion
        let line = lines.count
        var name = node.kind + (label.isEmpty ? "" : " " + Self.quoted(label))
        let named = !label.isEmpty || !value.isEmpty
        if field || button || named {
            var center = ""
            if (button || field), let area = WindowInput.frame(element), let origin = windowFrame {
                center = " (\(Int(area.midX-origin.minX)),\(Int(area.midY-origin.minY)))"
            }
            show(depth, name + (value.isEmpty ? "" : " = " + Self.quoted(value)) + (node.enabled ? "" : " (off)") + center)
        }
        if !field, !(Self.leaves.contains(node.role) && !label.isEmpty) {
            let inner = field || button || named ? depth + 1 : depth
            let first = lines.count
            // A group’s own label also describes the first thing in it.
            var previous = label.isEmpty ? near : label
            for (index, child) in children(of: node).enumerated() {
                previous = try read(child, path: "\(path).\(index)", depth: inner, near: previous,
                                    ancestors: branch, navigation: inNavigation)
            }
            if button, label.isEmpty {
                let inside = lines[first...].map(\.text).joined(separator: " ")
                if MacWindowPolicy.isPrivate(inside, field: false) { return "" }
                if !inside.isEmpty { name += " with " + String(inside.prefix(200)) }
            }
        }
        guard node.enabled, field ? element.canSet(kAXValueAttribute) : button && element.canPress else { return "" }
        let navigationButton = (navigation || target.browserPID != nil) && !label.isEmpty
            && (node.role == kAXButtonRole || node.role == "AXLink" || node.role == kAXRadioButtonRole)
        controls.append(
            Control(element: element, name: name, label: Self.plain(label), editable: field, path: path, state: state, line: line,
                    navigationKey: navigationButton ? Self.hex(branch.finalize()) : nil))
        return ""
    }

    private mutating func children(of node: Node) -> [AXUIElement] {
        var children: [AXUIElement] = []
        // A long list may hold thousands of rows. Its visible ones are enough.
        if [kAXTableRole, kAXOutlineRole].contains(node.role) {
            children = node.element.elements(kAXVisibleRowsAttribute, limit: Self.childLimit + 1)
        }
        if children.isEmpty { children = node.element.elements(kAXChildrenAttribute, limit: Self.childLimit + 1) }
        if children.count > Self.childLimit { limited = true }
        return Array(children.prefix(Self.childLimit))
    }

    /// One line without hidden characters or repeated spaces.
    static func plain(_ text: String) -> String {
        let plain = String(
            String.UnicodeScalarView(
                text.unicodeScalars.prefix(2000).map {
                    MacTaskText.unsuitable($0) || $0.properties.generalCategory == .format ? " " : $0
                }))
        return plain.split(separator: " ").joined(separator: " ")
    }

    /// On-screen text is untrusted, so it stays on one line and can't reorder what's around it.
    static func quoted(_ text: String) -> String {
        if MacWindowPolicy.hidesText(text) { return "“[Text that may contain a credential was hidden.]”" }
        let short = plain(text)
        return "“" + short.prefix(200) + (short.count > 200 || text.unicodeScalars.count > 2000 ? "…" : "") + "”"
    }
}

struct Node {
    let element: AXUIElement
    let role: String
    let subrole: String
    let enabled: Bool
    let secure: Bool
    let terminal: Bool
    /// Everything that names the control, shown or not.
    let names: [String]
    let label: String

    init?(_ element: AXUIElement) {
        let keys = [
            kAXRoleAttribute, kAXSubroleAttribute, kAXEnabledAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
            kAXPlaceholderValueAttribute, kAXHelpAttribute, kAXIdentifierAttribute, "AXDOMIdentifier", "AXDOMClassList",
            kAXTitleUIElementAttribute,
        ]
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &result) == .success,
            let values = result as? [AnyObject], values.count == keys.count, let role = values[0] as? String
        else { return nil }
        self.element = element
        self.role = role
        subrole = values[1] as? String ?? ""
        // Some controls don't say. Only a clear no counts.
        enabled = values[2] as? Bool ?? true
        secure = subrole == kAXSecureTextFieldSubrole || role == kAXSecureTextFieldSubrole
        terminal = (values[9] as? [String])?.contains { $0.hasPrefix("xterm") } == true
        // A title element is usually the text beside a field.
        let title = AXUIElement.from(values[10])?.value(kAXValueAttribute) as? String ?? ""
        let shown = [values[3] as? String ?? "", title] + values[4...6].map { $0 as? String ?? "" }
        label = shown.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        names = shown + values[7...8].map { $0 as? String ?? "" }
    }

    var navigationRegion: Bool {
        if subrole == "AXLandmarkNavigation" || subrole == "AXSourceList" { return true }
        // Some web views expose their sidebars only as named AX groups.
        return role == kAXGroupRole && ["sidebar", "navigation", "threads", "chats", "المحادثات"].contains(label.lowercased())
    }

    var kind: String {
        let name = NSAccessibility.Role(rawValue: role).description(with: nil) ?? ""
        return name.isEmpty ? "element" : name
    }

    /// Never call this for a private control.
    func readValue() -> String {
        guard role != kAXWindowRole, !secure else { return "" }
        let value = element.value(kAXValueAttribute)
        return value as? String ?? (value as? NSNumber)?.stringValue ?? ""
    }

    func state(value: String) -> [String] { [role, subrole, "\(enabled)", value] + names }
}

extension AXUIElement {
    fileprivate static func from(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    func value(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success ? value : nil
    }

    func element(_ name: String) -> AXUIElement? { .from(value(name)) }

    fileprivate func elements(_ name: String, limit: Int) -> [AXUIElement] {
        var values: CFArray?
        guard AXUIElementCopyAttributeValues(self, name as CFString, 0, limit, &values) == .success else { return [] }
        return (values as? [AnyObject] ?? []).compactMap(AXUIElement.from)
    }

    func canSet(_ name: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, name as CFString, &settable) == .success && settable.boolValue
    }

    fileprivate var canPress: Bool {
        var names: CFArray?
        return AXUIElementCopyActionNames(self, &names) == .success
            && (names as? [String])?.contains(kAXPressAction) == true
    }
}
