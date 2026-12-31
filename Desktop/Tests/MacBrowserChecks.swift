import AppKit

/// A synthetic browser window: a page that keeps changing, then the window's own toolbar.
extension MacWindowChecks {
    static func browser() throws {
        var page = BrowserFixture()
        func reset() {
            page.on { $0.window.orderOut(nil) }
            page = BrowserFixture()
            page.show()
        }
        func focused(_ text: String) throws -> String { try act("inspect", app, text) }

        reset()
        var report = try inspect()
        let share = reference("Share", in: report)
        for name in ["Back", "Address"] {
            let known = reference(name, in: report)
            page.on { page in
                page.status.stringValue = "Up 12%"
                page.addRow()
                page.window.title = "(2) Prices 12:05"
            }
            check(reference(name, in: try inspect()) == known, "a live page changed \(name)")
        }
        let back = reference("Back", in: report)
        func names(for reference: String) throws -> [String] {
            try MacWindowTree.holding(reference, target: target).controls.map(\.label)
        }
        check(try !names(for: back).contains("Share"), "a toolbar press read the page")
        check(try names(for: share).contains("Share"), "a page press didn’t read the page")
        _ = try act("press", app, back)
        check(page.pressed == ["Back"], "pressed \(page.pressed)")
        _ = try act("set_text", app, reference("Address", in: report), "example.org")
        check(page.on { $0.address.stringValue } == "example.org", "the address field has other text")
        expect(.stale, "a page’s own toolbar after the page changed") { try act("press", app, share) }
        print("PASS a browser’s toolbar while its page changes")

        let changes: [(String, (BrowserFixture) -> Void)] = [
            ("address", { $0.go("https://example.com/other") }),
            ("page without an address", { $0.go(nil) }),
            ("title", { $0.window.title = "Checkout" }),
            ("label", { $0.back.setAccessibilityLabel("Delete history") }),
            ("help", { $0.back.setAccessibilityHelp("Deletes everything") }),
            ("role", { $0.back.setAccessibilityRole(.link) }),
            ("position among the others", { $0.swap() }),
            ("toolbar name", { $0.toolbar.setAccessibilityLabel("Other tools") }),
            ("closed", { $0.back.removeFromSuperview() }),
            ("off", { $0.back.isEnabled = false }),
        ]
        for (name, change) in changes {
            reset()
            let known = reference("Back", in: try inspect())
            page.on(change)
            expect(.stale, "toolbar after another \(name)") { try act("press", app, known) }
            check(page.pressed.isEmpty, "\(name) pressed \(page.pressed)")
        }
        // Another window with the same page, title and place.
        reset()
        let known = reference("Back", in: try inspect())
        let first = page
        reset()
        expect(.stale, "the same page in another window") { try act("press", app, known) }
        check(first.pressed.isEmpty && page.pressed.isEmpty, "pressed in another window")
        // With both open, nothing tells them apart, so only a whole reading counts.
        first.on { $0.window.order(.below, relativeTo: page.window.windowNumber) }
        RunLoop.main.run(until: .now + 0.2)
        let either = reference("Back", in: try inspect())
        for fixture in [first, page] { fixture.on { $0.status.stringValue = "Up 13%" } }
        expect(.stale, "one of two windows in the same place") { try act("press", app, either) }
        first.on { $0.window.orderOut(nil) }

        reset()
        let moved = reference("Back", in: try inspect())
        page.on { page in MainActor.assumeIsolated { page.window.setFrameOrigin(NSPoint(x: 120, y: 90)) } }
        check(reference("Back", in: try inspect()) == moved, "moving the window changed Back")

        reset()
        let tree = try MacWindowTree(target: target)
        guard let control = tree.controls.first(where: { $0.label == "Back" }) else { fail("no Back") }
        check(tree.isCurrent(control), "Back isn’t current")
        page.on { $0.go("https://example.com/other") }
        check(!tree.isCurrent(control), "the page changed after the reading")

        // “Delete” in a mail app’s toolbar depends on the selected message.
        for address in [nil, "about:blank"] as [String?] {
            reset()
            page.on { $0.go(address) }
            let known = reference("Back", in: try inspect())
            page.on { $0.status.stringValue = "Another selection" }
            expect(.stale, "a toolbar without a website") { try act("press", app, known) }
        }
        check(page.pressed.isEmpty, "a refused toolbar pressed \(page.pressed)")
        print("PASS stale toolbars")

        reset()
        page.on { $0.addMany() }
        report = try inspect()
        check(report.utf8.count <= MacWindowActions.outputLimit, "\(report.utf8.count) bytes")
        check(report.hasSuffix(MacWindowTree.leftOut), "the limit isn’t shown")
        check(!report.contains("Deep offer"), "the fixture isn’t long enough")
        check(reference("Back", in: report) == reference("Back", in: try focused("back")), "Back after a long page")

        report = try focused("deep OFFER")
        check(report.utf8.count < 4096, "a focused reading has \(report.utf8.count) bytes")
        let lines = report.components(separatedBy: "\n")
        check(lines[0].hasPrefix("App: \(app)") && lines[1].hasPrefix("Window [win_"), "headers:\n\(report)")
        check(!report.contains("Row 0 "), "the beginning of the page:\n\(report)")
        for text in ["button “Deep offer”", "“Beside the offer”", "“Offers”", "[Focus: 1 match. Other lines were left out.]"] {
            check(report.contains(text), "no \(text) in:\n\(report)")
        }
        _ = try act("press", app, reference("Deep offer", in: report))
        check(page.pressed == ["Deep offer"], "pressed \(page.pressed)")
        check(try focused("not on this page").hasSuffix("[Focus: no matches.]"), "no matches")
        report = try focused("Row")
        check(report.utf8.count <= MacWindowActions.outputLimit, "\(report.utf8.count) bytes")
        check(report.contains(" matches fit. Use a longer phrase for the rest.]"), "too many matches:\n\(report.suffix(200))")
        print("PASS a focused reading of a long page")

        reset()
        check(try focused("hold to see").contains(" also “Click to go back, hold to see history” [ax_"), "help")
        let bookmark = try focused("Bookmark")
        check(bookmark.contains("(checked)") && reference("Bookmark", in: bookmark).hasPrefix("ax_"), "switch:\n\(bookmark)")
        check(try focused("end of the story").contains("the end of the story"), "text past what a line shows")
        for hidden in ["hunter2", "ghp_", "recovery code", "secret-id"] {
            let report = try MacWindowActions.perform(["inspect", app, hidden], on: target)
            check(report.hasSuffix("[Focus: no matches.]"), "found \(hidden) in:\n\(report)")
        }
        for shown in ["Back", "Password", "Photo", "Unlock"] {
            let report = try focused(shown)
            for hidden in ["hunter2", "ghp_", "4711", "secret-id", "example.com/live"] {
                check(!report.contains(hidden), "\(shown) showed \(hidden) in:\n\(report)")
            }
        }
        page.on { $0.window.orderOut(nil) }
        print("PASS other names and private text in a focused reading")
    }
}

/// `setAccessibilityURL(nil)` keeps the address from before, so the page answers for itself.
final class PageView: NSView {
    var address: URL?
    override func accessibilityURL() -> URL? { address }
}

final class BrowserFixture: NSObject, @unchecked Sendable {
    let window = NSWindow(
        contentRect: NSRect(x: 80, y: 80, width: 500, height: 400), styleMask: [.titled], backing: .buffered,
        defer: false)
    let status = NSTextField(labelWithString: "Up 11%")
    let address = NSTextField(string: "example.com")
    let toolbar = NSView(frame: NSRect(x: 0, y: 360, width: 500, height: 40))
    let back: NSButton
    private let page = PageView(frame: NSRect(x: 0, y: 0, width: 500, height: 360))
    private let reload: NSButton
    private(set) var pressed: [String] = []

    override init() {
        (back, reload) = MainActor.assumeIsolated {
            (NSButton(title: "Back", target: nil, action: nil), NSButton(title: "Reload", target: nil, action: nil))
        }
        super.init()
        MainActor.assumeIsolated {
            window.title = "(1) Prices 12:04"
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            for (view, role) in [(page, NSAccessibility.Role(rawValue: "AXWebArea")), (toolbar, .toolbar)] {
                view.setAccessibilityElement(true)
                view.setAccessibilityRole(role)
                window.contentView!.addSubview(view)
            }
            go("https://example.com/live")
            place(status, in: page)
            let tools = group("Page tools", .toolbar)
            place(button("Share"), in: tools)
            let story = NSTextField(labelWithString: String(repeating: "Once upon a time. ", count: 30) + "This is the end of the story.")
            place(story, in: page)
            let secure = NSSecureTextField(string: "hunter2")
            secure.setAccessibilityLabel("Unlock")
            secure.setAccessibilityHelp("PIN 4711")
            place(secure, in: page)
            let photo = button("Photo")
            photo.setAccessibilityHelp("ghp_" + String(repeating: "a", count: 30))
            photo.setAccessibilityIdentifier("secret-id")
            place(photo, in: page)
            let note = NSTextField(labelWithString: "Note")
            note.setAccessibilityHelp("Your recovery code is 4711")
            place(note, in: page)

            back.setAccessibilityRole(.popUpButton)
            back.setAccessibilityHelp("Click to go back, hold to see history")
            let bookmark = NSButton(checkboxWithTitle: "Bookmark", target: nil, action: nil)
            bookmark.state = .on
            address.setAccessibilityLabel("Address")
            for (index, view) in [back, reload, address, bookmark].enumerated() {
                (view as? NSButton)?.target = self
                (view as? NSButton)?.action = #selector(press)
                view.frame = NSRect(x: index * 110, y: 5, width: 100, height: 24)
                toolbar.addSubview(view)
            }
        }
    }

    @MainActor private func group(_ label: String, _ role: NSAccessibility.Role) -> NSView {
        let group = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 60))
        group.setAccessibilityElement(true)
        group.setAccessibilityRole(role)
        group.setAccessibilityLabel(label)
        page.addSubview(group)
        return group
    }

    @MainActor private func place(_ view: NSView, in parent: NSView) {
        view.frame = NSRect(x: 10, y: 10, width: 200, height: 24)
        parent.addSubview(view)
    }

    @MainActor private func button(_ title: String) -> NSButton {
        NSButton(title: title, target: self, action: #selector(press))
    }

    func go(_ address: String?) {
        MainActor.assumeIsolated { page.address = address.flatMap(URL.init(string:)) }
    }

    func swap() { MainActor.assumeIsolated { toolbar.addSubview(reload, positioned: .below, relativeTo: back) } }

    func addRow() { MainActor.assumeIsolated { place(NSTextField(labelWithString: "Another row"), in: page) } }

    func addMany() {
        MainActor.assumeIsolated {
            for index in 0..<250 {
                place(button("Row \(index) " + String(repeating: "long ", count: 30)), in: page)
            }
            let offers = group("Offers", .group)
            place(NSTextField(labelWithString: "Beside the offer"), in: offers)
            place(button("Deep offer"), in: offers)
        }
    }

    @objc private func press(_ sender: NSButton) {
        MainActor.assumeIsolated {
            pressed.append(sender.title)
            status.stringValue = "Pressed \(sender.title)"
        }
    }

    /// Alone, so Accessibility takes it as the main window though the app stays inactive.
    func show() {
        on { page in
            MainActor.assumeIsolated {
                for window in NSApp.windows where window !== page.window { window.orderOut(nil) }
                page.window.orderBack(nil)
                page.window.makeMain()
            }
        }
        // The window server lists a new window a moment later.
        RunLoop.main.run(until: .now + 0.2)
    }

    @discardableResult func on<Value>(_ body: (BrowserFixture) -> Value) -> Value {
        defer { RunLoop.main.run(until: .now + 0.05) }
        return body(self)
    }
}
