import AppKit
import Carbon.HIToolbox
import WebKit

/// The menu bar, the menu bar item, the system-wide shortcut, zoom and the "Add to iolite Draft"
/// service, around the web client in a web view.
///
/// The page keeps its own keys: a focused web view offers each key to the page first, and the menu
/// gets only what the page leaves. A menu item that stands for something in the page presses the
/// page's own shortcut (`Web/src/features/shell/keyboard.ts`), so keep the two in step.
///
/// Scripts run in an isolated content world: they share the page's document, not its JavaScript.
@MainActor
final class MacMenus: NSObject, NSMenuItemValidation, NSMenuDelegate {
    static let zoomKey = "DesktopZoom"
    static let hotKeyKey = "DesktopQuickMessageHotKey"

    /// The native app's steps (UsualUI/Theme/Zoom.swift).
    private static let zoomLevels: [Double] = [0.8, 0.9, 1, 1.1, 1.25, 1.5]
    /// The native app's limit for a selection (MacIntake).
    private static let maxDraftBytes = 100_000
    private static let guide = URL(
        string: "https://github.com/3mrr4dy/iolite/blob/main/docs/guides/user-guide.md")!

    private weak var webView: WKWebView?
    private let show: () -> Void
    private let reload: () -> Void
    private let signIn: () -> Void

    private var isInstalled = false
    private var previousMenu: NSMenu?
    private var statusItem: NSStatusItem?
    private var quickMessageItem: NSMenuItem?
    private var hotKey: HotKey?
    private var commandItems: [NSMenuItem] = []
    var stopCommand: ((String) -> Void)?

    private func stopItem() -> NSMenuItem {
        let control = item("Stop Mac Command", #selector(stopRunning(_:)))
        control.isHidden = true
        commandItems.append(control)
        return control
    }

    @objc private func stopRunning(_ sender: NSMenuItem) {
        if let token = sender.representedObject as? String { stopCommand?(token) }
    }

    func commandChanged(_ token: String?) {
        for control in commandItems {
            control.isHidden = token == nil
            control.representedObject = token
        }
        statusItem?.button?.title = token == nil ? "" : "  ◼"
        statusItem?.button?.imagePosition = token == nil ? .imageOnly : .imageLeading
        statusItem?.button?.setAccessibilityLabel(token == nil ? "iolite" : "iolite, Mac command running")
    }

    /// Text from the service that isn't in a message box yet. Kept in memory only.
    private var waitingText: [String] = []
    private var delivery: Task<Void, Never>?
    private let intake: DraftIntake

    init(
        webView: WKWebView, show: @escaping () -> Void, reload: @escaping () -> Void,
        signIn: @escaping () -> Void
    ) {
        self.webView = webView
        self.show = show
        self.reload = reload
        self.signIn = signIn
        intake = DraftIntake(webView: webView, show: show)
        super.init()
        webView.pageZoom = Self.initialZoom
    }

    /// Call from `applicationDidFinishLaunching`, so a service that launched the app finds it.
    func install(systemIntegration: Bool = true) {
        guard !isInstalled else { return }
        isInstalled = true
        previousMenu = NSApp.mainMenu
        NSApp.mainMenu = makeMainMenu()
        guard systemIntegration else { return }
        installStatusItem()
        updateHotKey()
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }

    func uninstall() {
        guard isInstalled else { return }
        isInstalled = false
        delivery?.cancel()
        delivery = nil
        intake.cancel()
        waitingText = []
        hotKey?.unregister()
        hotKey = nil
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
        commandItems.removeAll()
        quickMessageItem = nil
        if NSApp.servicesProvider as? MacMenus === self { NSApp.servicesProvider = nil }
        NSApp.servicesMenu = nil
        NSApp.windowsMenu = nil
        NSApp.helpMenu = nil
        NSApp.mainMenu = previousMenu
        previousMenu = nil
    }

    /// For the app delegate's `applicationDockMenu(_:)`. macOS adds the windows, Hide and Quit.
    func dockMenu() -> NSMenu {
        menu("", [
            item("Quick Message", #selector(quickMessage)),
            web("New Bot", .newBot),
            web("Search", .search),
        ])
    }

    // MARK: - The menu bar

    private func makeMainMenu() -> NSMenu {
        let services = NSMenu(title: "Services")
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        servicesItem.submenu = services

        let app = menu("iolite", [
            system("About iolite", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Settings…", #selector(openSettings), ","),
            .separator(),
            servicesItem,
            .separator(),
            system("Hide iolite", #selector(NSApplication.hide(_:)), "h"),
            system(
                "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            system("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            system("Quit iolite", #selector(NSApplication.terminate(_:)), "q"),
        ])

        let file = menu("File", [
            web("New Bot", .newBot, "n"),
            web("New Room", .newRoom, "n", [.command, .shift]),
            web("New Chat", .newChat, "j", [.command, .control, .shift]),
            .separator(),
            web("Export Chat", .exportChat, "e", [.command, .shift]),
            .separator(),
            system("Close Window", #selector(NSWindow.performClose(_:)), "w"),
        ])

        // ⌘= shares its key with + on most keyboards.
        let zoomInWithEquals = item("Zoom In", #selector(zoomIn), "=")
        zoomInWithEquals.isHidden = true
        zoomInWithEquals.allowsKeyEquivalentWhenHidden = true

        let view = menu("View", [
            web("Show or Hide Sidebar", .sidebar, "s", [.command, .control]),
            web("Show or Hide Profile", .details, "i"),
            web("Show or Hide Terminal", .terminal, "j"),
            .separator(),
            item("Reload", #selector(reloadPage), "r"),
            .separator(),
            item("Actual Size", #selector(actualSize), "0"),
            item("Zoom In", #selector(zoomIn), "+"),
            zoomInWithEquals,
            item("Zoom Out", #selector(zoomOut), "-"),
            .separator(),
            system("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])

        let chat = menu("Chat", [
            web("Dictate", .dictate, "m", [.command, .control]),
            web("Saved Prompts", .savedPrompts, "p", [.command, .control]),
            web("Add Selection to Chat", .addSelection, "l", [.command, .control]),
            .separator(),
            item("Add Window Picture…", #selector(captureWindow)),
            item("Add Screen Area…", #selector(captureArea)),
            .separator(),
            web("Sessions", .sessions, "j", [.command, .control]),
            web("Go to Message, Heading or Day", .outline, "g", [.command, .control]),
            .separator(),
            // Where Safari keeps Stop, on the same key.
            web("Stop Reply", .stopReply, "."),
            stopItem(),
        ])

        let numbered = (1...9).map { web("Chat \($0)", .chat($0), "\($0)") }
        let go = menu("Go", [
            web("Search", .search, "k"),
            web("Library", .library, "l", [.command, .shift]),
            .separator(),
            item("Back", #selector(goBack), "["),
            item("Forward", #selector(goForward), "]"),
            .separator(),
            web("Previous Chat", .previousChat, "\t", [.control, .shift]),
            web("Next Chat", .nextChat, "\t", .control),
            submenu("Go to Chat", numbered),
        ])

        let window = menu("Window", [
            system("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            system("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            item("Show iolite", #selector(showWindow)),
            .separator(),
            system("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])

        let help = menu("Help", [
            item("iolite Help", #selector(openGuide)),
            web("Keyboard Shortcuts", .shortcuts, "/"),
        ])

        let main = NSMenu()
        for part in [app, file, makeEditMenu(), view, chat, go, window, help] {
            let holder = NSMenuItem(title: part.title, action: nil, keyEquivalent: "")
            holder.submenu = part
            main.addItem(holder)
        }
        NSApp.servicesMenu = services
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
        return main
    }

    /// The web view answers these through the responder chain, as a text view does. macOS adds
    /// its own Dictation and Emoji items.
    private func makeEditMenu() -> NSMenu {
        menu("Edit", [
            system("Undo", Selector(("undo:")), "z"),
            system("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            system("Cut", #selector(NSText.cut(_:)), "x"),
            system("Copy", #selector(NSText.copy(_:)), "c"),
            system("Paste", #selector(NSText.paste(_:)), "v"),
            system(
                "Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v",
                [.command, .option, .shift]),
            system("Delete", #selector(NSText.delete(_:))),
            system("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            item("Add Waiting Text to Draft", #selector(addWaitingText)),
            // In the open chat; with none open, search everything.
            web("Find", .find, "f"),
            .separator(),
            submenu("Spelling and Grammar", [
                system("Show Spelling and Grammar", #selector(NSText.showGuessPanel(_:)), ":"),
                system("Check Document Now", #selector(NSText.checkSpelling(_:)), ";"),
                .separator(),
                system(
                    "Check Spelling While Typing", #selector(NSTextView.toggleContinuousSpellChecking(_:))),
                system("Check Grammar with Spelling", #selector(NSTextView.toggleGrammarChecking(_:))),
                system(
                    "Correct Spelling Automatically",
                    #selector(NSTextView.toggleAutomaticSpellingCorrection(_:))),
            ]),
            submenu("Substitutions", [
                system("Show Substitutions", #selector(NSTextView.orderFrontSubstitutionsPanel(_:))),
                .separator(),
                system("Smart Quotes", #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:))),
                system("Smart Dashes", #selector(NSTextView.toggleAutomaticDashSubstitution(_:))),
                system("Text Replacement", #selector(NSTextView.toggleAutomaticTextReplacement(_:))),
            ]),
            submenu("Transformations", [
                system("Make Upper Case", #selector(NSResponder.uppercaseWord(_:))),
                system("Make Lower Case", #selector(NSResponder.lowercaseWord(_:))),
                system("Capitalize", #selector(NSResponder.capitalizeWord(_:))),
            ]),
            submenu("Speech", [
                system("Start Speaking", #selector(NSTextView.startSpeaking(_:))),
                system("Stop Speaking", #selector(NSTextView.stopSpeaking(_:))),
            ]),
        ])
    }

    private func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.items = items
        return menu
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu(title, items)
        return holder
    }

    /// Goes to whatever in the responder chain takes it.
    private func system(
        _ title: String, _ action: Selector, _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private func item(
        _ title: String, _ action: Selector, _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = system(title, action, key, modifiers)
        item.target = self
        return item
    }

    private func web(
        _ title: String, _ command: WebCommand, _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = item(title, #selector(pressInPage(_:)), key, modifiers)
        item.representedObject = command
        return item
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(connectPhone): return pageTakesCommands
        case #selector(pressInPage(_:)), #selector(captureWindow), #selector(captureArea):
            return pageTakesCommands
        case #selector(reloadPage), #selector(openSettings): return !hasSheet
        case #selector(goBack): return !hasSheet && webView?.canGoBack == true
        case #selector(goForward): return !hasSheet && webView?.canGoForward == true
        case #selector(zoomIn): return webView != nil && zoom < Self.zoomLevels.last!
        case #selector(zoomOut): return webView != nil && zoom > Self.zoomLevels.first!
        case #selector(actualSize): return webView != nil && zoom != 1
        case #selector(addWaitingText):
            menuItem.isHidden = waitingText.isEmpty
            return !waitingText.isEmpty && delivery == nil
        default: return true
        }
    }

    private var hasSheet: Bool { webView?.window?.attachedSheet != nil }

    private var pageTakesCommands: Bool {
        guard let webView, !hasSheet else { return false }
        return ["http", "https"].contains(webView.url?.scheme?.lowercased() ?? "")
    }

    // MARK: - Actions

    @objc private func showWindow() { bringForward() }
    @objc private func connectPhone() {
        bringForward()
        guard pageTakesCommands else { return }
        Task {
            let opened = await run("return !document.dispatchEvent(new Event('iolite-connect-phone', {cancelable: true}))")
            if opened as? Bool != true {
                notice("Phone link unavailable", "Wait for iolite to open. This Mac build needs the private HTTPS address of your iolite server.")
            }
        }
    }

    @objc private func openSettings() {
        bringForward()
        Task {
            let opened = await run("return !document.dispatchEvent(new Event('iolite:open-settings', {cancelable: true}))")
            guard opened as? Bool != true else { return }
            if await run("return !!document.querySelector('[data-mac-sign-in]')") as? Bool == true {
                signIn()
            } else {
                notice("Settings aren’t ready", "Wait for iolite to finish opening or reconnect to your gateway.")
            }
        }
    }
    @objc private func reloadPage() { reload() }
    @objc private func goBack() { webView?.goBack() }
    @objc private func goForward() { webView?.goForward() }
    @objc private func captureWindow() { capture(.window) }
    @objc private func captureArea() { capture(.area) }
    @objc private func openGuide() { NSWorkspace.shared.open(Self.guide) }

    private func capture(_ kind: DraftIntake.Kind) {
        intake.start(kind) { [weak self] title, detail in self?.notice(title, detail) }
    }

    private var isInFront: Bool { NSApp.isActive && webView?.window?.isKeyWindow == true }

    private func bringForward() {
        if !isInFront { show() }
        guard let webView, !hasSheet else { return }
        webView.window?.makeFirstResponder(webView)
    }

    /// Opens the window ready to type.
    @objc private func quickMessage() {
        bringForward()
        guard pageTakesCommands else { return }
        Task { _ = await run(Self.focusScript) }
    }

    /// The shortcut again puts the app away, back to the one you were in.
    private func hotKeyPressed() {
        if isInFront, !hasSheet { NSApp.hide(nil) } else { quickMessage() }
    }

    @objc private func pressInPage(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? WebCommand else { return }
        bringForward()
        guard pageTakesCommands else { return NSSound.beep() }
        Task {
            // The page takes a key only when it has something to do for it.
            if await run(Self.pressScript, ["keys": command.keys.map(\.event)]) as? Bool != true {
                NSSound.beep()
            }
        }
    }

    private func run(_ script: String, _ arguments: [String: Any] = [:]) async -> Any? {
        guard let webView else { return nil }
        return try? await webView.callAsyncJavaScript(
            script, arguments: arguments, in: nil, contentWorld: .defaultClient)
    }

    // MARK: - Zoom

    private var zoom: Double { Double(webView?.pageZoom ?? 1) }

    private static var initialZoom: Double {
        if CommandLine.arguments.contains("--self-test") { return 1 }
        let saved = UserDefaults.standard.double(forKey: Self.zoomKey)
        guard saved.isFinite, saved > 0 else { return 1 }
        return Self.zoomLevels.min { abs($0 - saved) < abs($1 - saved) }!
    }

    private func setZoom(_ level: Double?) {
        guard let level else { return }
        if !CommandLine.arguments.contains("--self-test") { UserDefaults.standard.set(level, forKey: Self.zoomKey) }
        webView?.pageZoom = level
        (webView?.window as? ConversationWindow)?.syncHeader()
    }

    @objc private func actualSize() { setZoom(1) }
    @objc private func zoomIn() { setZoom(Self.zoomLevels.first { $0 > zoom }) }
    @objc private func zoomOut() { setZoom(Self.zoomLevels.last { $0 < zoom }) }

    // MARK: - The menu bar item

    private func installStatusItem() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // macOS remembers an item that was taken out and brings the next one back hidden.
        status.isVisible = true
        if let url = Bundle.main.url(forResource: "IoTemplate", withExtension: "svg"),
           let mark = NSImage(contentsOf: url) {
            mark.isTemplate = true
            status.button?.image = mark
        } else {
            status.button?.image = NSImage(
                systemSymbolName: "bubble.left.and.bubble.right", accessibilityDescription: "iolite")
        }
        status.button?.setAccessibilityLabel("iolite")
        let quick = item("Quick Message", #selector(quickMessage))
        let menu = menu("iolite", [
            stopItem(),
            quick,
            item("Open iolite", #selector(showWindow)),
            item("Connect Phone by QR…", #selector(connectPhone)),
            web("Search", .search),
            item("Settings…", #selector(openSettings)),
            .separator(),
            // From here, iolite stays behind the app you're taking a picture of.
            item("Add Window Picture…", #selector(captureWindow)),
            item("Add Screen Area…", #selector(captureArea)),
            .separator(),
            system("Quit iolite", #selector(NSApplication.terminate(_:)), "q"),
        ])
        menu.delegate = self
        status.menu = menu
        statusItem = status
        quickMessageItem = quick
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        quickMessageItem?.title = hotKey.map { "Quick Message (\($0.label))" } ?? "Quick Message"
    }

    // MARK: - The system-wide shortcut

    /// On until it's switched off, as in the native app.
    private var wantsHotKey: Bool {
        UserDefaults.standard.object(forKey: Self.hotKeyKey) as? Bool ?? true
    }

    private func updateHotKey() {
        hotKey?.unregister()
        hotKey = wantsHotKey ? HotKey { [weak self] in self?.hotKeyPressed() } : nil
    }

    var shortcut: String? { hotKey?.label }

    func setShortcut(_ turnOn: Bool) {
        guard turnOn != (hotKey != nil) else { return }
        UserDefaults.standard.set(turnOn, forKey: Self.hotKeyKey)
        updateHotKey()
        if turnOn, hotKey == nil {
            notice(
                "The shortcut is unavailable",
                "macOS or another app uses ⌥Space and ⌃⌥Space. Free one of them, then turn this on again.")
        }
    }

    // MARK: - "Add to iolite Draft" in other apps' Services menu

    /// `NSServices` in Config/Info.plist names this. The text goes after what's in the open chat's
    /// message box, for you to read and send. macOS hands over a pasteboard of its own.
    @objc func addToUsualBot(
        _ board: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard board.types?.contains(.fileURL) != true else {
            error.pointee = "iolite takes text here. To send files, drag them onto the chat."
            return
        }
        let text = (board.string(forType: .string) ?? "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .newlines)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error.pointee = "Select some text, then try again."
            return
        }
        let waitingBytes = waitingText.reduce(0) { $0 + $1.utf8.count }
        guard waitingBytes + text.utf8.count <= Self.maxDraftBytes else {
            error.pointee = "Choose a shorter selection."
            return
        }
        waitingText.append(text)
        bringForward()
        deliver()
    }

    @objc private func addWaitingText() {
        bringForward()
        deliver()
    }

    /// One at a time and in order, each let go only once it's in the box.
    private func deliver() {
        guard delivery == nil, !waitingText.isEmpty else { return }
        delivery = Task { [weak self] in
            // The service may have just launched the app: the chat takes a moment to open.
            let start = ContinuousClock.now
            while !Task.isCancelled {
                guard let self, let text = self.waitingText.first else { break }
                if self.pageTakesCommands,
                    await self.run(Self.insertScript, ["text": text]) as? Bool == true
                {
                    if !Task.isCancelled, !self.waitingText.isEmpty { self.waitingText.removeFirst() }
                    continue
                }
                let patience: Duration = self.isStarting ? .seconds(20) : .seconds(2)
                if ContinuousClock.now - start > patience { break }
                try? await Task.sleep(for: .milliseconds(400))
            }
            guard let self, !Task.isCancelled else { return }
            self.delivery = nil
            if !self.waitingText.isEmpty {
                self.notice(
                    "Your text is waiting",
                    "Open a chat and close anything over it. Then choose Edit › Add Waiting Text to Draft.")
            }
        }
    }

    private var isStarting: Bool {
        if webView?.isLoading == true || webView?.url == nil { return true }
        guard let launched = NSRunningApplication.current.launchDate else { return false }
        return Date.now.timeIntervalSince(launched) < 20
    }

    private func notice(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        if let window = webView?.window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    // MARK: - Scripts

    /// The shell's listener is on the window. Sent from the body, not the focused field, so a draft
    /// in the message box doesn't take a menu's arrow keys as its own.
    private static let pressScript = """
        const press = (type, key) => !document.body.dispatchEvent(
          new KeyboardEvent(type, { ...key, bubbles: true, cancelable: true, composed: true }))
        for (const key of keys) {
          const taken = press('keydown', key)
          press('keyup', key)
          if (taken) return true
        }
        return false
        """

    /// The visible message box, unless a dialog is over it (`isModalOpen` in useShortcuts.ts).
    static let findBox = """
        const findBox = () => {
          if (document.querySelector('[role="dialog"][data-state="open"], [role="alertdialog"][data-state="open"]')) return null
          const boxes = [...document.querySelectorAll('textarea[data-typing-target]')]
            .filter((box) => box.offsetParent !== null && !box.disabled && !box.readOnly)
          return boxes.find((box) => box === document.activeElement) ?? boxes[0] ?? null
        }
        """

    private static let focusScript =
        findBox + """

            const box = findBox()
            box?.focus()
            return !!box
            """

    /// Offered as a paste first: the message box attaches a long one as a text file (longPaste.ts)
    /// and leaves a short one to be typed. A blank line keeps right-to-left and left-to-right text in
    /// paragraphs of their own, each read its own way. `insertText` keeps ⌘Z working.
    private static let insertScript =
        findBox + """

            const box = findBox()
            if (!box) return false
            box.focus()
            const end = box.value.length
            box.setSelectionRange(end, end)
            const clipboardData = new DataTransfer()
            clipboardData.setData('text/plain', text)
            const paste = new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true })
            if (!box.dispatchEvent(paste)) return true
            const before = box.value
            const gap = before.trim() === '' ? '' : before.endsWith('\\n\\n') ? '' : before.endsWith('\\n') ? '\\n' : '\\n\\n'
            const added = gap + text
            if (!document.execCommand('insertText', false, added) && box.value === before) {
              box.setRangeText(added, end, end, 'end')
              box.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: added }))
            }
            box.scrollTop = box.scrollHeight
            return box.value !== before
            """
}

// MARK: - The page's shortcuts

/// A key as the page's Mac shortcuts name it. `code` is the key's place, for layouts without Latin letters.
private struct WebKey {
    let key: String
    let code: String
    let modifiers: NSEvent.ModifierFlags

    init(_ key: String, _ code: String? = nil, _ modifiers: NSEvent.ModifierFlags = [.control, .command]) {
        self.key = key
        self.code = code ?? "Key\(key.uppercased())"
        self.modifiers = modifiers
    }

    var event: [String: Any] {
        [
            "key": key, "code": code,
            "metaKey": modifiers.contains(.command), "ctrlKey": modifiers.contains(.control),
            "altKey": modifiers.contains(.option), "shiftKey": modifiers.contains(.shift),
        ]
    }
}

/// What a menu item presses in the page: the first of these keys it takes.
private struct WebCommand {
    let keys: [WebKey]

    init(_ keys: WebKey...) { self.keys = keys }

    static let search = WebCommand(WebKey("k", nil, .command))
    static let newBot = WebCommand(WebKey("n"))
    static let newRoom = WebCommand(WebKey("n", nil, [.control, .command, .shift]))
    static let newChat = WebCommand(WebKey("j", nil, [.control, .command, .shift]))
    static let shortcuts = WebCommand(WebKey("/", "Slash"))
    static let dictate = WebCommand(WebKey("m"))
    static let savedPrompts = WebCommand(WebKey("p"))
    static let addSelection = WebCommand(WebKey("l"))
    static let sessions = WebCommand(WebKey("j"))
    static let outline = WebCommand(WebKey("g"))
    static let exportChat = WebCommand(WebKey("e", nil, [.control, .command, .shift]))
    static let stopReply = WebCommand(WebKey(".", "Period", .command))
    static let details = WebCommand(WebKey("i"))
    static let terminal = WebCommand(WebKey("`", "Backquote", .control))
    static let sidebar = WebCommand(WebKey("s"))
    static let library = WebCommand(WebKey("l", nil, [.control, .command, .shift]))
    static let previousChat = WebCommand(WebKey("ArrowUp", "ArrowUp", .option))
    static let nextChat = WebCommand(WebKey("ArrowDown", "ArrowDown", .option))
    static let find = WebCommand(WebKey("f", nil, [.option, .command]), WebKey("k", nil, .command))
    static func chat(_ number: Int) -> WebCommand {
        WebCommand(WebKey("\(number)", "Digit\(number)", .option))
    }
}

// MARK: - Hot key

/// ⌥Space, or ⌃⌥Space when something else has it, from any app. After App/macOS/HotKey.swift:
/// Carbon hot keys need no Accessibility access.
@MainActor
private final class HotKey {
    let label: String
    private var ref: EventHotKeyRef?

    private static var action: (() -> Void)?
    private static var handlerInstalled = false
    /// "UsBd": tags this app's hot key.
    private static let signature: OSType = 0x5573_4264

    /// `nil` when neither is free.
    init?(action: @escaping () -> Void) {
        let taken = Self.systemShortcuts()
        let choices: [(modifiers: UInt32, label: String)] = [
            (UInt32(optionKey), "⌥Space"), (UInt32(controlKey | optionKey), "⌃⌥Space"),
        ]
        for choice in choices where !taken.contains(where: { $0 == (UInt32(kVK_Space), choice.modifiers) }) {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(kVK_Space), choice.modifiers, EventHotKeyID(signature: Self.signature, id: 1),
                // The default lets other apps share a shortcut and compete for presses.
                GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
            if status == noErr, let ref {
                self.ref = ref
                label = choice.label
                Self.action = action
                Self.installHandler()
                return
            }
        }
        return nil
    }

    func unregister() {
        guard let ref else { return }
        UnregisterEventHotKey(ref)
        self.ref = nil
        Self.action = nil
    }

    /// Those macOS has switched on for itself. Carbon registers some of them anyway, and macOS
    /// still gets the presses.
    private static func systemShortcuts() -> [(UInt32, UInt32)] {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr,
            let keys = unmanaged?.takeRetainedValue() as? [[String: Any]]
        else { return [] }
        return keys.compactMap { key in
            guard key[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                let code = key[kHISymbolicHotKeyCode as String] as? Int,
                let modifiers = key[kHISymbolicHotKeyModifiers as String] as? Int
            else { return nil }
            return (UInt32(truncatingIfNeeded: code), UInt32(truncatingIfNeeded: modifiers))
        }
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        var pressed = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ in
                // Carbon delivers application events on the main thread.
                MainActor.assumeIsolated { HotKey.action?() }
                return noErr
            }, 1, &pressed, nil, nil)
        handlerInstalled = status == noErr
    }
}
