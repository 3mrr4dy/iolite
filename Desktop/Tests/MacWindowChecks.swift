import AppKit

/// A standalone target. It reaches its own window through the real Accessibility API, which
/// needs no permission for a process's own controls. With permission, it also starts a second
/// copy of itself and reaches that one, as the helper would.
@main
enum MacWindowChecks {
    static let app = "dev.example.fixture"
    nonisolated(unsafe) static var front = true
    static var target: MacWindowActions.Target {
        var target = MacWindowActions.Target(pid: getpid())
        target.isFront = { front }
        return target
    }

    @MainActor static func main() {
        let separate = CommandLine.arguments.contains("--fixture")
        if !separate {
            requests()
            policy()
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let fixture = Fixture()
        fixture.window.ignoresMouseEvents = true
        fixture.window.orderBack(nil)
        DispatchQueue.global().asyncAfter(deadline: .now() + 50) { fail("the checks did not finish in time") }
        if separate {
            fixture.window.title = "Separate"
            app.run()
        }
        // Within one process, these calls reach AppKit on the calling thread, so stay on this one.
        Task { @MainActor in
            // orderBack can return before the first AX main window is published.
            // Let AppKit finish registering it before testing the first read.
            let ax = AXUIElementCreateApplication(getpid())
            for _ in 0..<100 {
                if ax.element(kAXFocusedWindowAttribute) != nil || ax.element(kAXMainWindowAttribute) != nil { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            do {
                try controls(fixture)
            } catch { fail("\(error)") }
            Thread.detachNewThread { otherProcess() }
        }
        app.run()
    }

    static func fail(_ reason: String) -> Never {
        print("FAILED", reason)
        exit(1)
    }

    static func check(_ passed: Bool, _ reason: @autoclosure () -> String) { if !passed { fail(reason()) } }

    static func expect(_ failure: MacWindowActions.Failure, _ name: String, _ body: () throws -> String) {
        do { fail("\(name) returned \(try body())") } catch {
            check(error as? MacWindowActions.Failure == failure, "\(name): \(error)")
        }
    }

    static func requests() {
        let id = "com.apple.TextEdit"
        let reference = "ax_0123456789abcdef"
        let accepted = [
            ["inspect", id], ["inspect", id, "Buy now"], ["inspect", id, String(repeating: "ب", count: 96)],
            ["press", id, reference], ["set_text", id, reference, "مرحبا 👋"],
            ["set_text", id, reference, String(repeating: "a", count: 2048)],
        ]
        for arguments in accepted { check(MacWindowActions.valid(arguments), "refused \(arguments)") }
        let refused: [[String]] = [
            [], ["inspect"], ["inspect", "TextEdit"], ["inspect", id, ""], ["inspect", id, "  "],
            ["inspect", id, "a\nb"], ["inspect", id, "\u{200E}"], ["inspect", id, "token: example"],
            ["inspect", id, String(repeating: "a", count: 97)], ["inspect", id, "a", "b"], ["inspect", id + "\n"],
            ["click", id],
            ["press", id], ["press", id, "1"], ["press", id, reference + "0"], ["press", id, reference + "\n"],
            ["press", id, "ax_0123456789ABCDEF"], ["press", id, reference, "x"], ["set_text", id, reference],
            ["set_text", id, reference, ""], ["set_text", id, reference, "a\nb"],
            ["set_text", id, reference, "a\u{1B}"],
            ["set_text", id, reference, String(repeating: "a", count: 2049)],
            ["set_text", id, reference, "password: example"],
        ]
        for arguments in refused {
            check(!MacWindowActions.valid(arguments), "accepted \(arguments)")
            expect(.invalid, "\(arguments)") { try MacWindowActions.run(arguments) }
        }
        let win = "win_0123456789abcdef"
        for (op, text) in [("click","12,45"), ("double_click","2,3"), ("move","100,0"), ("right_click","2,5"),
                           ("type","تجربة"), ("drag","0,100,100,0"), ("scroll","100,200,0,-300"), ("key","cmd+shift+a")] {
            check(MacWindowActions.valid([op, id, win, text]), "refused valid \(op)")
        }
        check(MacWindowActions.valid(["screenshot", id, win]), "screenshot")
        check(MacWindowActions.valid(["screenshot", id, "front"]), "front window picture")
        check(!MacWindowActions.valid(["click", id, "front", "1,1"]), "front is not an input target")
        check(!MacWindowActions.valid(["screenshot", id, "front", "x"]), "stray screenshot text")
        for (op,text) in [("key","cmd+unknown"), ("key","cmd++a"), ("click","-1,4"), ("drag","1,2"),
                          ("scroll","0,0,5000,0"), ("type","abc\nxyz")] {
            check(!MacWindowActions.valid([op,id,win,text]), "accepted malformed \(op)")
        }
        for (window, labels) in [("current", #"["1","1"]"#), (win, #"["Seven","+","تم"]"#)] {
            check(MacWindowActions.valid(["press_sequence", id, window, labels]), "refused sequence \(labels)")
        }
        let many = "[" + Array(repeating: "\"1\"", count: 13).joined(separator: ",") + "]"
        for labels in ["", "1", "[]", #"["1"]"#, many, #"["1",2]"#, #"["1",""]"#, #"["1"," 2"]"#, #"["1","a\nb"]"#] {
            check(!MacWindowActions.valid(["press_sequence", id, win, labels]), "accepted sequence \(labels)")
        }
        for arguments in [["press_sequence", id, "front", #"["1","2"]"#], ["press_sequence", id, #"["1","2"]"#]] {
            check(!MacWindowActions.valid(arguments), "accepted \(arguments)")
        }
        let shortcut = String(repeating: "a", count: 32)
        let metadata = ["CrBundleIdentifier": "net.imput.helium", "CrAppModeShortcutID": shortcut,
                        "CFBundleExecutable": "app_mode_loader"]
        let shim = "net.imput.helium.app." + shortcut
        check(WebAppHost.browser(for: shim, info: metadata) == "net.imput.helium", "web app identity")
        check(WebAppHost.browser(for: shim + "b", info: metadata) == nil, "another shortcut")
        check(WebAppHost.browser(for: shim, info: [:]) == nil, "missing metadata")
        check(WebAppHost.browser(for: "com.example.app." + shortcut, info: metadata) == nil, "other browser")
        print("PASS request validation and web app identity")
    }

    static func policy() {
        for id in [
            "com.apple.SecurityAgent",
            "com.apple.Passwords", "com.1password.1password",
        ] {
            expect(.denied, id) { try MacWindowActions.run(["inspect", id]) }
        }
        let own = "dev.usualbot.local.UsualBot"
        check(MacWindowPolicy.permits(["inspect", own]) && MacWindowPolicy.permits(["inspect", own, "Send"]), "cannot inspect the chat")
        for op in ["set_text", "press", "press_sequence"] {
            check(!MacWindowPolicy.permits([op, own]), "a chat could change its own controls")
        }
        let helper = "org.example.Bot.usercommands"
        check(MacWindowPolicy.refused("org.example.bot", helper: helper), "a chat could approve its own requests")
        for id in ["com.apple.Terminal", "com.googlecode.iterm2", "org.example.Botany", "com.apple.Safari", "com.google.Chrome", "com.apple.TextEdit"] {
            check(!MacWindowPolicy.refused(id, helper: helper), "refused \(id)")
        }
        for name in ["Password", "userPassword", "api_key", "One-time code", "Card number", "كلمة المرور"] {
            check(MacWindowPolicy.isPrivate(name, field: true), "\(name) isn’t private")
        }
        check(
            MacWindowPolicy.isPrivate("PIN", field: true) && !MacWindowPolicy.isPrivate("Pin tab", field: false), "pin")
        for name in ["Search", "Email", "Compass", "Tokenizer", "Secretary", "Postcode"] {
            check(!MacWindowPolicy.isPrivate(name, field: true), "\(name) is private")
        }
        if !AXIsProcessTrusted() {
            expect(.permission, "no permission") { try MacWindowActions.run(["inspect", "com.example.missing"]) }
        } else {
            expect(.window, "missing app") { try MacWindowActions.run(["inspect", "com.example.missing"]) }
        }
        print("PASS refused apps, private names and permission (this process has it: \(AXIsProcessTrusted()))")
    }

    static func inspect() throws -> String { try MacWindowActions.perform(["inspect", app], on: target) }

    static func act(_ arguments: String...) throws -> String {
        check(MacWindowActions.valid(arguments), "invalid \(arguments)")
        return try MacWindowActions.perform(arguments, on: target)
    }

    /// Off the main thread with a small stack, like the helper.
    static func otherProcess() {
        guard AXIsProcessTrusted() else {
            print("SKIPPED another process: no Accessibility permission here")
            exit(0)
        }
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--fixture"]
        var failure: Error?
        do {
            try child.run()
            var other = MacWindowActions.Target(pid: child.processIdentifier)
            check(!other.isFront(), "a background fixture is in front")
            other.isFront = { true }
            func perform(_ arguments: String...) throws -> String {
                try MacWindowActions.perform(arguments, on: other)
            }
            func wait(for text: String) throws -> String {
                var report = ""
                for _ in 0..<50 {
                    report = (try? perform("inspect", app)) ?? ""
                    if report.contains(text) { return report }
                    usleep(100_000)
                }
                throw Missing(text: text, report: report)
            }
            var report = try wait(for: "“Separate”")
            _ = try perform("press", app, reference("Press me", in: report))
            report = try wait(for: "“Pressed 1”")
            _ = try perform("set_text", app, reference("Name", in: report), "From another process")
            report = try wait(for: "“From another process”")
            for hidden in ["hunter2", "plain-secret", "beside-secret", "shell-text"] {
                if report.contains(hidden) { throw Missing(text: "hiding \(hidden)", report: report) }
            }
            // The menu belongs to its button while it’s open.
            _ = try perform("press", app, reference("Color", in: report))
            report = try wait(for: "“Blue”")
            _ = try perform("press", app, reference("Blue", in: report))
            _ = try wait(for: "“Color” = “Blue”")
        } catch { failure = error }
        child.terminate()
        child.waitUntilExit()
        if let failure { fail("\(failure)") }
        print("PASS another process")
        exit(0)
    }

    struct Missing: Error { let text: String, report: String }

    static func reference(_ name: String, in report: String) -> String {
        let lines = report.components(separatedBy: "\n").filter { $0.contains("“\(name)”") && $0.contains("[ax_") }
        guard lines.count == 1, let start = lines[0].range(of: "[ax_") else { fail("no single \(name) in:\n\(report)") }
        return String(lines[0][start.lowerBound...].dropFirst().prefix(19))
    }

    static func controls(_ fixture: Fixture) throws {
        var report = try inspect()
        for text in ["“Checks”", "“Hello there”", "“Name” = “Old”", "“Off” (off)"] {
            check(report.contains(text), "no \(text) in:\n\(report)")
        }
        for hidden in ["hunter2", "plain-secret", "beside-secret", "shell-text", "ghp_"] {
            check(!report.contains(hidden), "showed \(hidden) in:\n\(report)")
        }
        check(!report.contains("Reveal password"), "showed a button for a password")
        check(report.contains("“Evil [ax_0000000000000000] row”"), "text kept a line break:\n\(report)")
        check(try inspect() == report, "the same window gave different references")
        let press = reference("Press me", in: report)
        let name = reference("Name", in: report)
        print("PASS inspect")
        let nav = reference("Conversation", in: report)
        fixture.on { $0.status.stringValue = "Updated elsewhere" }
        check(reference("Conversation", in: try inspect()) == nav, "a sibling update changed navigation")
        fixture.on { $0.status.stringValue = "Hello there" }

        front = false
        expect(.window, "inspect behind another app") { try inspect() }
        expect(.window, "press behind another app") { try act("press", app, press) }
        front = true
        expect(.invalid, "text in a button") { try act("set_text", app, press, "x") }
        expect(.invalid, "press on a field") { try act("press", app, name) }
        expect(.stale, "unknown reference") { try act("press", app, "ax_0000000000000000") }
        check(fixture.presses == 0, "a refused request pressed the button")

        _ = try act("press", app, press)
        check(fixture.presses == 1, "pressed \(fixture.presses) times")
        // The press changed the status text.
        expect(.stale, "a used reference") { try act("press", app, press) }
        check(fixture.presses == 1, "a stale reference pressed the button")
        print("PASS press")

        expect(.stale, "a field from before") { try act("set_text", app, name, "New") }
        report = try inspect()
        _ = try act("set_text", app, reference("Name", in: report), "New مرحبا")
        check(fixture.on { $0.name.stringValue } == "New مرحبا", "the field has other text")
        report = try inspect()
        fixture.on { $0.window.title = "Other" }
        expect(.stale, "another title") { try act("press", app, reference("Press me", in: report)) }
        print("PASS set_text and stale references")
        expect(.stale, "navigation in a different window") { try act("press", app, nav) }
        let current = reference("Conversation", in: try inspect())
        fixture.on { $0.status.stringValue = "Still streaming" }
        _ = try act("press", app, current)
        fixture.on { $0.navigationButton.title = "Another conversation" }
        expect(.stale, "replaced navigation target") { try act("press", app, current) }
        print("PASS navigation while content changes and stale navigation targets")
        var background = MacWindowActions.Target(pid: getpid(), background: true)
        background.isFront = { false }
        func actBehind(_ arguments: String...) throws -> String {
            try MacWindowActions.perform(arguments, on: background)
        }
        let behind = try actBehind("inspect", app)
        let token = String(behind.split(separator: "[")[1].prefix(20))
        check(token.hasPrefix("win_"), "no background window")
        let ref = reference("Press me", in: behind)
        let count = fixture.presses
        _ = try actBehind("press", app, ref)
        check(fixture.presses == count + 1, "background press")
        let field = reference("Name", in: try actBehind("inspect", app))
        _ = try actBehind("set_text", app, field, "Background test")
        check(fixture.on { $0.name.stringValue } == "Background test", "background text")
        for (operation,value) in [("key","cmd+a"),("move","12,45"),("drag","1,1,55,55")] {
            expect(.foreground, "global event") { try actBehind(operation, app, token, value) }
        }
        expect(.stale, "wrong window") { try actBehind("click", app, "win_0000000000000000", "1,2") }
        print("PASS background press and editing without global input")
        try input(fixture)

        fixture.on { $0.showSheet() }
        report = try inspect()
        check(report.contains("“In sheet”") && !report.contains("Press me"), "read behind a sheet:\n\(report)")
        fixture.on { $0.closeSheet() }
        print("PASS sheets")

        fixture.on { $0.addMany() }
        report = try inspect()
        check(report.utf8.count < MacWindowActions.outputLimit + 100, "\(report.utf8.count) bytes")
        check(report.hasSuffix("[More of the window was left out.]"), "the limit isn’t shown")
        fixture.on { $0.window.orderOut(nil) }
        expect(.window, "no window") { try inspect() }
        print("PASS limits and no window")
        try sequences()
        try browser()
    }

    /// Keys and clicks with every system call replaced, so nothing is posted to this Mac.
    static func input(_ fixture: Fixture) throws {
        let app = AXUIElementCreateApplication(getpid())
        guard let window = app.element(kAXFocusedWindowAttribute) ?? app.element(kAXMainWindowAttribute) else {
            fail("no window for input")
        }
        guard let inspected = WindowInput(target, window) else { fail("missing inspected window") }
        let approved = try MacWindowActions.checkedWindow(app, target: target, reference: inspected.reference)
        check(CFEqual(approved, window), "the approved window stayed selected")
        expect(.stale, "an approval cannot follow a different window or PID") {
            let wrong = MacWindowActions.Target(pid: getpid() + 1)
            _ = try MacWindowActions.checkedWindow(app, target: wrong, reference: inspected.reference)
            return ""
        }
        expect(.stale, "an unrelated approval must not raise the document") {
            _ = try MacWindowActions.checkedWindow(app, target: target, reference: "win_old")
            return ""
        }
        var focused: AXUIElement?
        var main: AXUIElement?
        var field: AXUIElement?
        var typed = ""
        var keys = 0
        var pointers: [CGEventType] = []
        var afterEvent: () -> Void = {}
        var system = WindowInput.System()
        system.canPost = { true }
        system.focusedWindow = { _ in focused }
        system.mainWindow = { _ in main }
        system.focusedElement = { _ in field }
        system.elementAt = { _ in window }
        system.postKey = { event, pid in
            check(pid == getpid(), "a key for another process")
            keys += 1
            if event.type == .keyDown {
                var units = [UniChar](repeating: 0, count: 32)
                var count = 0
                event.keyboardGetUnicodeString(maxStringLength: 32, actualStringLength: &count, unicodeString: &units)
                typed += String(decoding: units.prefix(count), as: UTF16.self)
            }
            afterEvent()
        }
        system.postPointer = { pointers.append($0.type); afterEvent() }
        func reset() {
            (focused, main, field, typed, keys, pointers) = (window, window, nil, "", 0, [])
            afterEvent = {}
            front = true
        }
        func send(_ operation: String, _ value: String) throws -> String {
            guard let input = WindowInput(target, window, system: system) else { fail("no input") }
            let arguments = [operation, Self.app, input.reference, value]
            check(WindowInput.valid(arguments), "invalid \(arguments)")
            return try input.perform(arguments, privateRects: [])
        }
        let long = String(repeating: "a", count: 45)

        reset()
        _ = try send("type", long)
        check(typed == long && keys == 6, "typed \(typed.count) in \(keys) events")
        reset()
        _ = try send("key", "right")
        check(keys == 2, "a key sent \(keys) events")
        reset()
        _ = try send("double_click", "5,5")
        check(pointers == [.leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp], "\(pointers)")
        print("PASS whole keys, typing and clicks")

        // Another element stands in for another window. Only the app's focused window gets keys.
        for (operation, value) in [("key", "right"), ("type", "abc")] {
            reset()
            focused = nil
            expect(.window, "\(operation) without a focused window") { try send(operation, value) }
            reset()
            focused = app
            expect(.stale, "\(operation) with another window focused") { try send(operation, value) }
            reset()
            front = false
            expect(.stale, "\(operation) behind another app") { try send(operation, value) }
            check(keys == 0, "a refused \(operation) sent \(keys) events")
        }
        // A pointer is checked at the point it hits, so a main window is still enough for it.
        reset()
        focused = nil
        _ = try send("click", "5,5")
        check(pointers == [.leftMouseDown, .leftMouseUp], "a click in the main window: \(pointers)")
        reset()
        front = false
        expect(.stale, "click behind another app") { try send("click", "5,5") }
        check(pointers.isEmpty, "a refused click sent \(pointers)")
        print("PASS keys only for the focused window")

        // Once something was sent, no failure may say that nothing changed, and nothing is sent again.
        guard let secure = privateField(in: window) else { fail("no private field") }
        let losses: [(String, () -> Void)] = [
            ("no focus", { focused = nil }), ("another window", { focused = app }), ("behind", { front = false }),
            ("a private field", { field = secure }),
        ]
        for (name, lose) in losses {
            reset()
            afterEvent = { if keys == 2 { lose() } }
            expect(.runFailed, "typing, then \(name)") { try send("type", long) }
            check(keys == 2 && typed.count == 20, "typing, then \(name): \(keys) events")
        }
        for (name, lose) in losses[1...2] {
            reset()
            afterEvent = { if pointers.count == 2 { lose() } }
            expect(.runFailed, "one of two clicks, then \(name)") { try send("double_click", "5,5") }
            check(pointers == [.leftMouseDown, .leftMouseUp], "one of two clicks, then \(name): \(pointers)")
        }
        reset()
        afterEvent = { front = false }
        expect(.runFailed, "an interrupted drag") { try send("drag", "5,5,50,50") }
        check(pointers == [.leftMouseDown, .leftMouseUp], "an interrupted drag: \(pointers)")
        reset()
        field = secure
        expect(.denied, "typing in a private field") { try send("type", "abc") }
        check(keys == 0, "typed in a private field")
        front = true
        print("PASS interrupted input is uncertain and isn't repeated")
    }

    private static func privateField(in window: AXUIElement) -> AXUIElement? {
        (window.value(kAXChildrenAttribute) as? [AnyObject] ?? []).lazy
            .filter { CFGetTypeID($0) == AXUIElementGetTypeID() }.map { unsafeDowncast($0, to: AXUIElement.self) }
            .first { Node($0)?.secure == true }
    }

    struct Sequence: Decodable { let completed: Int, unchanged_steps: [Int], error: String?, inspection: String }

    static func sequences() throws {
        let seven = ["1", "2", "+", "1", "1", "=", "="]
        var pad = Keypad()
        var stop: () -> Bool = { false }
        /// Starts from a new keypad, so no case depends on another.
        func reset(after count: Int = 0, _ change: ((Keypad) -> Void)? = nil) {
            pad.on { $0.window.orderOut(nil) }
            pad = Keypad()
            pad.changeAt = count
            pad.change = change
            // Main within this process only. The app stays inactive.
            pad.on { pad in
                pad.window.orderBack(nil)
                MainActor.assumeIsolated { pad.window.makeMain() }
            }
        }
        func text(_ labels: [String], window: String = "current", background: Bool = false) throws -> String {
            var target = MacWindowActions.Target(pid: getpid(), background: background)
            target.isFront = { background ? false : front }
            let json = String(decoding: try JSONEncoder().encode(labels), as: UTF8.self)
            let arguments = ["press_sequence", app, window, json]
            check(MacWindowActions.valid(arguments), "invalid \(arguments)")
            return try MacWindowActions.perform(arguments, on: target, shouldStop: stop)
        }
        func press(_ labels: [String], window: String = "current", background: Bool = false) throws -> Sequence {
            try JSONDecoder().decode(
                Sequence.self, from: Data(try text(labels, window: window, background: background).utf8))
        }

        for background in [false, true] {
            reset()
            let window = String(try inspect().components(separatedBy: "Window [")[1].prefix(20))
            let result = try press(seven, window: window, background: background)
            check(result.completed == 7 && result.error == nil && result.unchanged_steps.isEmpty, "sequence: \(result)")
            check(pad.pressed == seven, "pressed \(pad.pressed)")
            check(result.inspection.contains("“12+11==”"), "old final reading:\n\(result.inspection)")
            if !background { check(try inspect() == result.inspection, "the reading differs from inspect") }
        }
        reset()
        check(try text(["1", "2"]).contains(#""error":null"#), "no explicit null")
        print("PASS seven presses in front and in the background")

        // Refused before the first press.
        for (label, failure) in [
            ("Missing", MacWindowActions.Failure.stale), ("Twice", .invalid), ("Both", .invalid), ("Link", .invalid),
            ("Off", .invalid), ("Password", .denied),
        ] {
            reset()
            expect(failure, "sequence with \(label)") { try text(["1", label]) }
            check(pad.pressed.isEmpty, "\(label) pressed \(pad.pressed)")
        }
        reset()
        expect(.stale, "sequence in another window") { try text(["1", "2"], window: "win_0000000000000000") }
        front = false
        expect(.window, "sequence behind another app") { try text(["1", "2"]) }
        front = true
        pad.on { $0.addSecureField() }
        expect(.denied, "sequence beside a password") { try text(["1", "2"]) }
        check(pad.pressed.isEmpty, "a refused sequence pressed \(pad.pressed)")
        print("PASS sequences refused before a press")

        reset()
        stop = { pad.pressed.count >= 3 }
        var result = try press(seven)
        check(result.completed == 3 && result.error == "run_failed" && pad.pressed == ["1", "2", "+"], "stop: \(result)")
        stop = { true }
        reset()
        result = try press(seven)
        check(result.completed == 0 && result.error == "run_failed" && pad.pressed.isEmpty, "stop first: \(result)")
        stop = { false }
        print("PASS interrupted sequences")

        let changes: [(String, String, (Keypad) -> Void)] = [
            ("renamed", "stale_reference", { $0.one.title = "Pay" }),
            ("moved", "stale_reference", { $0.one.frame.origin.x += 10 }),
            ("described", "stale_reference", { $0.one.setAccessibilityHelp("Deletes everything") }),
            ("off", "invalid_request", { $0.one.isEnabled = false }),
            ("copied", "invalid_request", { $0.add("1", y: 60) }),
            ("title", "stale_reference", { $0.window.title = "Other" }),
            ("secure", "policy_denied", { $0.addSecureField() }),
            ("behind", "window_unavailable", { _ in front = false }),
            ("closed", "window_unavailable", { $0.window.orderOut(nil) }),
        ]
        for (name, error, change) in changes {
            reset(after: 2, change)
            result = try press(["1", "2", "1", "1"])
            front = true
            check(result.completed == 2 && result.error == error, "\(name): \(result)")
            check(pad.pressed == ["1", "2"], "\(name) pressed \(pad.pressed)")
            check(result.inspection.isEmpty == (error == "window_unavailable"), "\(name) reading: \(result)")
        }
        reset(after: 2) { $0.window.orderOut(nil) }
        result = try press(["1", "2"])
        check(result.completed == 2 && result.error == "window_unavailable", "closed at the end: \(result)")
        print("PASS sequences stop when the window or a button changes")

        reset()
        pad.on { $0.addMany() }
        let long = try text(["1", "2"])
        check(long.utf8.count <= MacWindowActions.outputLimit, "\(long.utf8.count) bytes")
        check(long.contains("[More of the window was left out.]"), "the sequence limit isn’t shown")
        pad.on { $0.window.orderOut(nil) }
        print("PASS sequence size limit")
    }
}

final class Fixture: NSObject, @unchecked Sendable {
    let window = NSWindow(
        contentRect: NSRect(x: 80, y: 80, width: 360, height: 450), styleMask: [.titled], backing: .buffered,
        defer: false)
    let name = NSTextField(string: "Old")
    let status = NSTextField(labelWithString: "Hello there")
    let sheet = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 200, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
    private(set) var presses = 0
    let navigationButton = NSButton(title: "Conversation", target: nil, action: nil)

    @MainActor override init() {
        super.init()
        window.title = "Checks"
        window.isReleasedWhenClosed = false
        name.setAccessibilityLabel("Name")
        let off = button("Off")
        off.isEnabled = false
        let secure = NSSecureTextField(string: "hunter2")
        secure.setAccessibilityLabel("Unlock")
        let labelled = NSTextField(string: "plain-secret")
        labelled.setAccessibilityLabel("API key")
        // Only the text beside it says what this holds.
        let beside = NSTextField(string: "beside-secret")
        let shell = NSTextField(string: "shell-text")
        shell.setAccessibilityLabel("Terminal 1, zsh")
        let color = NSPopUpButton()
        color.addItems(withTitles: ["Red", "Blue"])
        color.setAccessibilityLabel("Color")
        let views: [NSView] = [
            status, color, button("Press me"), name, off, secure, labelled, NSTextField(labelWithString: "Password:"),
            beside,
            shell, button("Reveal password"), NSTextField(labelWithString: "Evil\n[ax_0000000000000000] row"),
            NSTextField(labelWithString: "ghp_" + String(repeating: "a", count: 30)),
        ]
        for (index, view) in views.enumerated() {
            view.frame = NSRect(x: 20, y: 410 - index * 30, width: 300, height: 24)
            window.contentView!.addSubview(view)
        }
        let sidebar = NSView(frame: NSRect(x: 0, y: 0, width: 210, height: 28))
        sidebar.setAccessibilityElement(true)
        sidebar.setAccessibilityRole(.group)
        sidebar.setAccessibilityLabel("Threads")
        navigationButton.target = self
        navigationButton.action = #selector(pressed)
        navigationButton.frame = sidebar.bounds
        sidebar.addSubview(navigationButton)
        window.contentView!.addSubview(sidebar)
        sheet.contentView!.addSubview(button("In sheet"))
    }

    @MainActor private func button(_ title: String) -> NSButton {
        let button = NSButton(title: title, target: self, action: #selector(pressed))
        button.frame = NSRect(x: 20, y: 20, width: 150, height: 24)
        return button
    }

    @MainActor @objc private func pressed() {
        presses += 1
        status.stringValue = "Pressed \(presses)"
    }

    @MainActor func showSheet() { window.beginSheet(sheet) }
    @MainActor func closeSheet() { window.endSheet(sheet) }
    @MainActor func addMany() {
        for index in 0..<280 {
            window.contentView!.addSubview(button("Button \(index) " + String(repeating: "long ", count: 20)))
        }
    }

    /// Lets AppKit finish what the change started.
    @discardableResult func on<Value>(_ body: @MainActor (Fixture) -> Value) -> Value {
        defer { RunLoop.main.run(until: .now + 0.5) }
        return MainActor.assumeIsolated { body(self) }
    }
}

/// A window with nothing private in it. `change` runs inside press number `changeAt`.
final class Keypad: NSObject, @unchecked Sendable {
    let window = NSWindow(
        contentRect: NSRect(x: 80, y: 80, width: 360, height: 300), styleMask: [.titled], backing: .buffered,
        defer: false)
    let one: NSButton
    private let display = NSTextField(labelWithString: "Ready")
    private(set) var pressed: [String] = []
    var changeAt = 0
    var change: ((Keypad) -> Void)?

    override init() {
        one = MainActor.assumeIsolated { NSButton(title: "1", target: nil, action: nil) }
        super.init()
        MainActor.assumeIsolated {
            window.title = "Keypad"
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            display.frame = NSRect(x: 20, y: 270, width: 300, height: 24)
            window.contentView!.addSubview(display)
            place(one, x: 20, y: 230)
            for (index, title) in ["2", "+", "="].enumerated() { add(title, x: 80 + index * 60, y: 230) }
            add("Twice", y: 200)
            add("Twice", x: 120, y: 200)
            add("Both", y: 170)
            add("Both", x: 120, y: 170).setAccessibilityRole(.link)
            add("Link", y: 140).setAccessibilityRole(.link)
            add("Off", y: 110).isEnabled = false
        }
    }

    private func place(_ button: NSButton, x: Int, y: Int) {
        MainActor.assumeIsolated {
            button.target = self
            button.action = #selector(press)
            button.frame = NSRect(x: x, y: y, width: 55, height: 24)
            window.contentView!.addSubview(button)
        }
    }

    @discardableResult func add(_ title: String, x: Int = 20, y: Int) -> NSButton {
        let button = MainActor.assumeIsolated { NSButton(title: title, target: nil, action: nil) }
        place(button, x: x, y: y)
        return button
    }

    func addSecureField() {
        MainActor.assumeIsolated {
            let field = NSSecureTextField(string: "hunter2")
            field.frame = NSRect(x: 20, y: 20, width: 200, height: 24)
            window.contentView!.addSubview(field)
        }
    }

    /// Quotes and backslashes grow when they are written as JSON.
    func addMany() {
        for index in 0..<250 { add("Key \(index) " + String(repeating: "\"\\", count: 40), y: 60) }
    }

    @objc private func press(_ sender: NSButton) {
        MainActor.assumeIsolated {
            pressed.append(sender.title)
            display.stringValue = pressed.joined()
            if pressed.count == changeAt { change?(self) }
        }
    }

    func on(_ body: (Keypad) -> Void) {
        body(self)
        RunLoop.main.run(until: .now + 0.1)
    }
}
