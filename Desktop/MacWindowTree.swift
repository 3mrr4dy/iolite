import AppKit
import ApplicationServices
import CryptoKit

/// One bounded reading. Navigation buttons stay addressable while a separate
/// pane streams content, and so does a browser's own toolbar while its page changes.
/// Forms and other actions still require the whole reading.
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
        /// Only in a window's own toolbar. It counts together with the page's address (`pageKey`).
        let toolbarKey: String?
    }

    struct Line {
        let depth: Int
        let text: String
        /// In the window's own toolbar, not one that a page draws.
        var toolbar = false
        /// What a focus is compared with. Text that may hold a credential is never in it.
        var search: [String] = []
        /// Its other names, such as help, and whether a switch is on. Only a focused reading shows them.
        var alternates: [String] = []
        var toggle = ""
        var suffix = ""
    }

    /// Where an element is, for the references of the controls in it.
    private struct Place {
        var branch: SHA256
        /// The same without the counters that a browser adds to its window's name.
        var steady: SHA256
        var navigation = false
        var toolbar = false
        var page = false
    }

    /// The last part is for the window's own controls, which may come after a very long page.
    private static let pageNodeLimit = 2500
    private static let nodeLimit = 3000
    private static let childLimit = 300
    private static let depthLimit = 80
    private static let fields: Set = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]
    private static let buttons: Set = [
        kAXButtonRole, "AXLink", kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole,
        kAXDisclosureTriangleRole, kAXMenuItemRole, kAXCellRole, kAXRowRole, kAXImageRole,
    ]
    /// These have a name of their own, so the text inside only repeats it.
    private static let leaves: Set = [kAXButtonRole, "AXLink", kAXCheckBoxRole, kAXRadioButtonRole]
    private static let toolbarRoles: Set = [
        kAXButtonRole, "AXLink", kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole,
        kAXTextFieldRole, kAXComboBoxRole,
    ]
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
    /// The outermost web pages and their addresses, which are never shown.
    private var pages: [(element: AXUIElement, address: String)] = []
    private let skipsPages: Bool
    private var windowName = ""
    private var windowKey: String?
    private(set) var controls: [Control] = []
    private(set) var privateRects: [CGRect] = []
    /// Labels of every button, link, checkbox and radio button, including those that are off.
    private(set) var pressLabels: [String] = []
    private var record = SHA256()
    private var seen = 0
    private(set) var limited = false
    private(set) var digest = ""

    /// The reading that `reference` is checked against. A toolbar's needs no page content, which is
    /// most of the time a browser's window takes.
    static func holding(_ reference: String, target: MacWindowActions.Target) throws -> MacWindowTree {
        let outline = try MacWindowTree(target: target, skipsPages: true)
        if outline.pages.isEmpty || outline.control(reference)?.toolbarKey != nil { return outline }
        return try MacWindowTree(target: target)
    }

    init(target: MacWindowActions.Target, skipsPages: Bool = false) throws {
        self.target = target
        self.skipsPages = skipsPages
        let pid = target.pid
        app = AXUIElementCreateApplication(pid)
        guard let window = Self.frontWindow(app) else { throw MacWindowActions.Failure.window }
        self.window = window
        windowFrame = WindowInput.frame(window)
        windowName = Self.steady(window.value(kAXTitleAttribute) as? String ?? "")
        windowKey = Self.key(of: windowFrame, pid: pid)
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            throw MacWindowActions.Failure.window
        }
        // A process number can be used again, so its start time counts too.
        note(["\(pid)", "\(info.pbi_start_tvsec).\(info.pbi_start_tvusec)"])
        _ = try read(window, path: "0", depth: 0, near: "", place: Place(branch: record, steady: record))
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
        // Its reference doesn't cover the page's content, so check that this is still the same page.
        if pageKey != nil, control.toolbarKey != nil {
            guard Self.steady(window.value(kAXTitleAttribute) as? String ?? "") == windowName,
                pages.allSatisfy({ Self.address(of: $0.element) == $0.address })
            else { return false }
        }
        return Node(control.element).map { $0.state(value: $0.readValue()) } == control.state
    }

    /// Every line, with the references of its controls.
    var referenced: [Line] {
        var lines = lines
        for control in controls { lines[control.line].suffix = " [\(reference(control))]" }
        return lines
    }

    /// What a browser's toolbar acts on. `nil` in any other window: what a toolbar's button does there,
    /// such as deleting the selected message, depends on content that only the whole reading covers.
    private var pageKey: String? {
        guard let windowKey, pages.contains(where: { MacWindowActions.matches($0.address, #"(?i)\Ahttps?://"#) })
        else { return nil }
        var record = SHA256()
        Self.append([windowKey] + pages.map(\.address), to: &record)
        return Self.hex(record.finalize())
    }

    private func reference(_ control: Control) -> String {
        var key = control.navigationKey ?? digest
        if let toolbar = control.toolbarKey, let pageKey { key = toolbar + pageKey }
        return "ax_" + Self.hex(SHA256.hash(data: Data((key + "/" + control.path).utf8))).prefix(16)
    }

    /// Tells apart two windows that show the same page. `nil` when they are also in the same place.
    private static func key(of frame: CGRect?, pid: pid_t) -> String? {
        guard let frame else { return nil }
        func numbers(_ option: CGWindowListOption) -> [Int] {
            (CGWindowListCopyWindowInfo(option, kCGNullWindowID) as? [[CFString: Any]] ?? []).compactMap { window in
                guard window[kCGWindowOwnerPID] as? pid_t == pid, let bounds = window[kCGWindowBounds] as? NSDictionary,
                    CGRect(dictionaryRepresentation: bounds) == frame
                else { return nil }
                return window[kCGWindowNumber] as? Int
            }
        }
        // Another tab of the same window can be a window too, but not one on the screen.
        var found = numbers(.optionOnScreenOnly)
        if found.isEmpty { found = numbers(.optionAll) }
        guard found.count < 2 else { return nil }
        return found.first.map { "window \($0)" } ?? "\(frame)"
    }

    private static func address(of page: AXUIElement) -> String {
        let value = page.value(kAXURLAttribute)
        return (value as? URL)?.absoluteString ?? value as? String ?? ""
    }

    /// A title such as “(3) Inbox” or “12:04 left” without what counts by itself.
    static func steady(_ text: String) -> String {
        text.replacingOccurrences(of: #"\A\s*[(\[]\p{Nd}+\+?[)\]]\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\p{Nd}+"#, with: "#", options: .regularExpression)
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

    private mutating func show(_ depth: Int, _ text: String, node: Node, value: String, toolbar: Bool) {
        func open(_ text: String) -> String? {
            let plain = Self.plain(text)
            return plain.isEmpty || MacWindowPolicy.hidesText(text) ? nil : plain
        }
        // Text is shown by its value. Any label it also has is one of its other names.
        let label = node.role == kAXStaticTextRole && !value.isEmpty ? "" : node.label
        var line = Line(depth: depth, text: text, toolbar: toolbar)
        for name in node.spoken.compactMap(open)
        where name != Self.plain(label) && !line.alternates.contains(name) && !MacWindowPolicy.isPrivate(name, field: true) {
            line.alternates.append(name)
        }
        if node.role == kAXCheckBoxRole || node.role == kAXRadioButtonRole {
            line.toggle = ["0": " (not checked)", "1": " (checked)", "2": " (mixed)"][value] ?? ""
        }
        line.search = [label, value].compactMap(open) + line.alternates
        if node.role != kAXStaticTextRole { line.search.append(node.kind) }
        lines.append(line)
    }

    /// `near` is the label just before this element. Returns the text that labels what follows it.
    private mutating func read(
        _ element: AXUIElement, path: String, depth: Int, near: String, place: Place
    ) throws -> String {
        guard ContinuousClock.now < deadline else { throw MacWindowActions.Failure.window }
        guard seen < (place.page ? Self.pageNodeLimit : Self.nodeLimit), depth < Self.depthLimit else {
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
        let page = node.role == "AXWebArea"
        if page, !place.page {
            pages.append((element, Self.address(of: element)))
            if skipsPages {
                note([path, "skipped"])
                return ""
            }
        }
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
            if !text.isEmpty {
                show(depth, "text " + Self.quoted(text), node: node, value: value, toolbar: place.toolbar)
            }
            return text
        }

        // Include the window, path and named ancestors. Do not bind a web
        // button to progress values or dynamic descriptions of container nodes.
        var inner = place
        let identity = target.browserPID != nil && node.role == kAXGroupRole
            ? [node.role, node.subrole, label] : state
        Self.append([path, String(owner)] + identity, to: &inner.branch)
        inner.navigation = place.navigation || node.navigationRegion
        inner.page = place.page || page
        // A page can draw a toolbar too. What that one does may depend on the rest of the page.
        inner.toolbar = !inner.page && (place.toolbar || node.role == kAXToolbarRole)
        Self.append([path, String(owner)] + (inner.toolbar ? state : state.map(Self.steady)), to: &inner.steady)
        let line = lines.count
        var name = node.kind + (label.isEmpty ? "" : " " + Self.quoted(label))
        let named = !label.isEmpty || !value.isEmpty
        if field || button || named || node.role == kAXToolbarRole {
            var center = ""
            if (button || field), let area = WindowInput.frame(element), let origin = windowFrame {
                center = " (\(Int(area.midX-origin.minX)),\(Int(area.midY-origin.minY)))"
            }
            show(depth, name + (value.isEmpty ? "" : " = " + Self.quoted(value)) + (node.enabled ? "" : " (off)") + center,
                 node: node, value: value, toolbar: inner.toolbar)
        }
        if !field, !(Self.leaves.contains(node.role) && !label.isEmpty) {
            let deeper = field || button || named || node.role == kAXToolbarRole ? depth + 1 : depth
            let first = lines.count
            // A group’s own label also describes the first thing in it.
            var previous = label.isEmpty ? near : label
            for (index, child) in children(of: node).enumerated() {
                previous = try read(child, path: "\(path).\(index)", depth: deeper, near: previous, place: inner)
            }
            if button, label.isEmpty {
                let inside = lines[first...].map(\.text).joined(separator: " ")
                if MacWindowPolicy.isPrivate(inside, field: false) { return "" }
                if !inside.isEmpty { name += " with " + String(inside.prefix(200)) }
            }
        }
        guard node.enabled, field ? element.canSet(kAXValueAttribute) : button && element.canPress else { return "" }
        let navigationButton = (place.navigation || target.browserPID != nil) && !label.isEmpty
            && (node.role == kAXButtonRole || node.role == "AXLink" || node.role == kAXRadioButtonRole)
        controls.append(
            Control(element: element, name: name, label: Self.plain(label), editable: field, path: path, state: state, line: line,
                    navigationKey: navigationButton ? Self.hex(inner.branch.finalize()) : nil,
                    toolbarKey: place.toolbar && !label.isEmpty && Self.toolbarRoles.contains(node.role)
                        ? Self.hex(inner.steady.finalize()) : nil))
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
    /// Those of `names` that are written for people, not identifiers.
    let spoken: [String]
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
        spoken = shown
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
