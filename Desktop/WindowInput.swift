import AppKit
import ApplicationServices
import CryptoKit

/// Coordinates are local to the inspected front window, in points, from its top left.
/// Keys go only to this process. Pointer actions also verify the app at the hit point
/// before routing the gesture through the system's normal window hit testing.
struct WindowInput {
    typealias Failure = MacWindowActions.Failure
    static let operations = [
        "move", "click", "double_click", "right_click", "drag", "scroll", "key", "type", "screenshot", "read_screen",
    ]
    let target: MacWindowActions.Target
    let element: AXUIElement
    let bounds: CGRect
    let reference: String
    private let system: System

    /// What reaches macOS outside the window's own tree. The tests replace it, so they post nothing.
    struct System {
        var canPost: () -> Bool = { CGPreflightPostEventAccess() }
        var focusedWindow: (pid_t) -> AXUIElement? = {
            AXUIElementCreateApplication($0).element(kAXFocusedWindowAttribute)
        }
        var mainWindow: (pid_t) -> AXUIElement? = {
            AXUIElementCreateApplication($0).element(kAXMainWindowAttribute)
        }
        var focusedElement: (pid_t) -> AXUIElement? = {
            AXUIElementCreateApplication($0).element(kAXFocusedUIElementAttribute)
        }
        var elementAt: (CGPoint) -> AXUIElement? = { point in
            var hit: AXUIElement?
            let found = AXUIElementCopyElementAtPosition(
                AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
            return found == .success ? hit : nil
        }
        var postKey: (CGEvent, pid_t) -> Void = { $0.postToPid($1) }
        var postPointer: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    }

    init?(_ target: MacWindowActions.Target, _ element: AXUIElement, system: System = System()) {
        guard let frame = Self.frame(element), !frame.isEmpty, frame.width < 32768, frame.height < 32768 else {
            return nil
        }
        self.target = target
        self.element = element
        self.system = system
        bounds = frame
        let title = element.value(kAXTitleAttribute) as? String ?? ""
        let key = "\(target.pid)/\(frame)/\(title)"
        reference = "win_" + SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func frame(_ item: AXUIElement) -> CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let origin = item.value(kAXPositionAttribute), let dimensions = item.value(kAXSizeAttribute),
            CFGetTypeID(origin) == AXValueGetTypeID(), CFGetTypeID(dimensions) == AXValueGetTypeID(),
            AXValueGetValue(origin as! AXValue, .cgPoint, &point),
            AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
            [point.x, point.y, size.width, size.height].allSatisfy({ $0.isFinite })
        else { return nil }
        return CGRect(origin: point, size: size)
    }

    var description: String {
        "Window [\(reference)] \(Int(bounds.width)) x \(Int(bounds.height)) points, top left 0,0.\n"
    }

    static func numbers(_ value: String) -> [Int]? {
        let parts = value.split(separator: ",", omittingEmptySubsequences: false)
        let values = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == values.count, values.allSatisfy({ (-32767...32767).contains($0) }) else { return nil }
        return values
    }

    static func valid(_ args: [String]) -> Bool {
        if args.count == 3, args[0] == "screenshot", args[2] == "front" { return true }
        guard let op = args.first, operations.contains(op), args.count == (op == "screenshot" || op == "read_screen" ? 3 : 4),
            MacWindowActions.matches(args[2], #"\Awin_[0-9a-f]{16}\z"#)
        else { return false }
        if op == "screenshot" || op == "read_screen" { return true }
        let value = args[3]
        guard (1...2048).contains(value.utf8.count) else { return false }
        if op == "key" { return chord(value) != nil }
        if op == "type" {
            return !value.unicodeScalars.contains(where: MacTaskText.unsuitable) && !MacTaskText.hasCredential(value)
        }
        guard let n = numbers(value), n.count == (op == "drag" || op == "scroll" ? 4 : 2),
            n[0] >= 0, n[1] >= 0
        else { return false }
        if op == "scroll" { return abs(n[2]) <= 3000 && abs(n[3]) <= 3000 && (n[2] != 0 || n[3] != 0) }
        return n.allSatisfy { $0 >= 0 }
    }

    // Physical keys for menu shortcuts. Ordinary typing uses Unicode instead of a keyboard layout.
    private static let codes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36,
        "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
        ".": 47, "tab": 48, "space": 49, "`": 50, "backspace": 51, "escape": 53, "esc": 53, "home": 115,
        "pageup": 116, "delete": 117, "end": 119, "pagedown": 121, "left": 123, "right": 124, "down": 125, "up": 126,
    ]

    static func chord(_ value: String) -> (CGKeyCode, CGEventFlags)? {
        let keys = value.lowercased().split(separator: "+", omittingEmptySubsequences: false)
        guard keys.count <= 5, let last = keys.last, let code = codes[String(last)] else { return nil }
        var flags: CGEventFlags = []
        for modifier in keys.dropLast() {
            let flag: CGEventFlags
            switch modifier {
            case "cmd", "command": flag = .maskCommand
            case "shift": flag = .maskShift
            case "ctrl", "control": flag = .maskControl
            case "opt", "option", "alt": flag = .maskAlternate
            default: return nil
            }
            guard !flags.contains(flag) else { return nil }
            flags.insert(flag)
        }
        return (code, flags)
    }

    func verify() throws {
        guard target.eligible,
            let front = system.focusedWindow(target.pid) ?? system.mainWindow(target.pid),
            CFEqual(front, element), Self.frame(front) == bounds
        else { throw Failure.stale }
    }

    /// Keys go to the app's focused window, which its main window need not be. Without that focus the
    /// app drops them or gives them to another of its windows.
    private func verifyKeyboard() throws {
        try verify()
        guard let focused = system.focusedWindow(target.pid), CFEqual(focused, element) else { throw Failure.window }
    }

    func perform(_ args: [String], privateRects: [CGRect]) throws -> String {
        guard args[2] == reference || (args[0] == "screenshot" && args[2] == "front")
        else { throw Failure.stale }
        try verify()
        let op = args[0]
        if op == "screenshot" || op == "read_screen" {
            guard privateRects.isEmpty else { throw Failure.denied }
            return "\(target.pid),\(bounds.origin.x),\(bounds.origin.y),\(bounds.width),\(bounds.height)"
        }
        // Never post global keyboard or pointer events during background work.
        guard !target.background else { throw Failure.foreground }
        guard system.canPost() else { throw Failure.permission }
        let value = args[3]
        let source = CGEventSource(stateID: .privateState)
        var posted = false
        func point(_ x: Int, _ y: Int) throws -> CGPoint {
            let p = CGPoint(x: bounds.minX + CGFloat(x), y: bounds.minY + CGFloat(y))
            guard bounds.contains(p) else { throw Failure.invalid }
            guard !privateRects.contains(where: { $0.contains(p) }) else { throw Failure.denied }
            return p
        }
        func mouse(_ type: CGEventType, _ at: CGPoint, _ count: Int64 = 1) throws {
            let button: CGMouseButton = type == .rightMouseDown || type == .rightMouseUp ? .right : .left
            guard
                let event = CGEvent(
                    mouseEventSource: source, mouseType: type, mouseCursorPosition: at,
                    mouseButton: button)
            else { throw Failure.runFailed }
            event.setIntegerValueField(.mouseEventClickState, value: count)
            posted = true
            system.postPointer(event)
        }
        func hitTest(_ at: CGPoint) throws {
            var pid: pid_t = 0
            guard target.isFront(), let hit = system.elementAt(at), AXUIElementGetPid(hit, &pid) == .success,
                pid == target.pid || MacWindowPolicy.allowsContent(from: pid)
                    || (pid == target.browserPID && hit.element(kAXWindowAttribute).map { CFEqual($0, element) } == true)
            else { throw Failure.window }
            if let node = Node(hit),
                node.secure || node.names.contains(where: { MacWindowPolicy.isPrivate($0, field: true) })
            {
                throw Failure.denied
            }
        }
        func stroke(_ code: CGKeyCode, flags: CGEventFlags, units: [UniChar] = []) throws {
            try verifyKeyboard()
            let focused = system.focusedElement(target.pid)
            if let focused, let node = Node(focused) {
                guard !node.secure, !node.names.contains(where: { MacWindowPolicy.isPrivate($0, field: true) }),
                    !privateRects.contains(where: { Self.frame(focused)?.intersects($0) == true })
                else { throw Failure.denied }
            }
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
                let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
            else { throw Failure.runFailed }
            for event in [down, up] {
                event.flags = flags
                if !units.isEmpty { event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units) }
                posted = true
                system.postKey(event, target.pid)
            }
        }
        do {
            if op == "key", let (code, flags) = Self.chord(value) {
                try stroke(code, flags: flags)
            } else if op == "type" {
                var chunk: [UniChar] = []
                for scalar in value.unicodeScalars {
                    if chunk.count + scalar.utf16.count > 20 {
                        try stroke(0, flags: [], units: chunk)
                        usleep(12000)
                        chunk.removeAll(keepingCapacity: true)
                    }
                    chunk.append(contentsOf: scalar.utf16)
                }
                if !chunk.isEmpty { try stroke(0, flags: [], units: chunk) }
            } else {
                guard let n = Self.numbers(value) else { throw Failure.invalid }
                let start = try point(n[0], n[1])
                try hitTest(start)
                switch op {
                case "scroll":
                    guard
                        let event = CGEvent(
                            scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                            wheel1: Int32(-n[3]), wheel2: Int32(-n[2]), wheel3: 0)
                    else { throw Failure.runFailed }
                    event.location = start
                    posted = true
                    system.postPointer(event)
                case "move": try mouse(.mouseMoved, start)
                case "drag":
                    let end = try point(n[2], n[3])
                    try hitTest(end)
                    try mouse(.leftMouseDown, start)
                    var current = start
                    defer { try? mouse(.leftMouseUp, current) }
                    for i in 1...24 {
                        usleep(12000)
                        guard target.isFront() else { throw Failure.runFailed }
                        let f = CGFloat(i) / 24
                        current = CGPoint(x: start.x + (end.x - start.x) * f, y: start.y + (end.y - start.y) * f)
                        try mouse(.leftMouseDragged, current)
                    }
                default:
                    let right = op == "right_click"
                    for count in 1...(op == "double_click" ? 2 : 1) {
                        if count == 2 { usleep(60000); try verify(); try hitTest(start) }
                        try mouse(right ? .rightMouseDown : .leftMouseDown, start, Int64(count))
                        usleep(18000)
                        try mouse(right ? .rightMouseUp : .leftMouseUp, start, Int64(count))
                    }
                }
            }
        } catch {
            // The other failures promise that nothing was changed. After the first event that isn't so.
            throw posted ? Failure.runFailed : error
        }
        return "Sent \(op) to \(args[1]). Inspect again to verify the result."
    }
}

extension MacWindowTree {
    /// Background delivery never calls the system hit test (which sees the app
    /// on top), changes the pasteboard, activates a window or posts global input.
    func backgroundAction(_ args: [String], input: WindowInput) throws -> String {
        typealias Failure = MacWindowActions.Failure
        guard target.background, args[2] == input.reference else { throw Failure.stale }
        try input.verify()
        switch args[0] {
        case "click":
            guard let coordinates = WindowInput.numbers(args[3]), coordinates.count == 2 else { throw Failure.invalid }
            let point = CGPoint(x: input.bounds.minX + CGFloat(coordinates[0]), y: input.bounds.minY + CGFloat(coordinates[1]))
            guard input.bounds.contains(point), !privateRects.contains(where: { $0.contains(point) })
            else { throw Failure.denied }
            let matches = controls.filter { !$0.editable && WindowInput.frame($0.element)?.contains(point) == true }
            guard matches.count == 1, let button = matches.first else { throw Failure.foreground }
            guard isCurrent(button), WindowInput.frame(button.element)?.contains(point) == true else { throw Failure.stale }
            guard AXUIElementPerformAction(button.element, kAXPressAction as CFString) == .success else { throw Failure.runFailed }
            return "The background control accepted the press. Inspect the window to verify the result."
        case "type":
            guard let focused = app.element(kAXFocusedUIElementAttribute),
                let field = controls.first(where: { $0.editable && CFEqual($0.element, focused) }),
                field.element.canSet(kAXSelectedTextAttribute) else { throw Failure.foreground }
            guard isCurrent(field) else { throw Failure.stale }
            guard AXUIElementSetAttributeValue(field.element, kAXSelectedTextAttribute as CFString, args[3] as CFString) == .success
            else { throw Failure.runFailed }
            return "Inserted text in the target field. Inspect the window to verify the result."
        default:
            throw Failure.foreground
        }
    }
}
