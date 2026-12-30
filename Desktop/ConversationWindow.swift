import AppKit
import WebKit

/// The page owns the header. AppKit owns the traffic lights, including
/// their tracking areas, accessibility, zoom menu and full-screen behaviour.
@MainActor
final class ConversationWindow: NSWindow, NSWindowDelegate {
    private weak var page: WKWebView?
    private var nativeFullScreen = false
    private var mouseDown: NSEvent?
    private var canDrag = false
    private var placing = false
    private var scheduled = false

    init(page: WKWebView) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1170, height: 764),
                   styleMask: [.titled, .resizable, .miniaturizable, .closable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        self.page = page
        title = "Usual Bot"
        isReleasedWhenClosed = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        // The unified toolbar gives the standard buttons room to move vertically
        // at large text sizes. Its transparent area passes clicks to WebKit.
        toolbarStyle = .unified
        toolbar = NSToolbar(identifier: "Conversation")
        minSize = NSSize(width: 700, height: 500)
        contentView = page
        delegate = self
        for button in buttons {
            button.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(layoutChanged),
                                                   name: NSView.frameDidChangeNotification, object: button)
        }
    }

    private var buttons: [NSButton] {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
    }

    // AppKit resets all three frames as one batch, including on first display.
    // Reposition once after that batch, never mid-way through it.
    @objc private func layoutChanged() {
        guard !placing, !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.scheduled = false
            self?.reposition()
        }
    }

    private func reposition() {
        guard !placing, !nativeFullScreen, !styleMask.contains(.fullScreen) else { return }
        placing = true
        defer { placing = false }
        // A window control stays in screen points. These centers fit even
        // the 87 CSS pixel rail at the smallest supported page zoom.
        for (i, button) in buttons.enumerated() {
            guard let parent = button.superview else { continue }
            let center = NSPoint(x: 19 + CGFloat(i) * 20, y: frame.height - 22)
            let pt = parent.convert(center, from: nil)
            let origin = NSPoint(x: (pt.x - button.frame.width / 2).rounded(),
                                 y: (pt.y - button.frame.height / 2).rounded())
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }

    /// Traffic lights use screen points. CSS pixels scale with the web view.
    /// Update only on navigation, zoom and full-screen transitions.
    func syncHeader() {
        guard let page else { return }
        reposition()
        let windowed = !nativeFullScreen && !styleMask.contains(.fullScreen)
        page.callAsyncJavaScript("""
            const root = document.documentElement
            if (!root) return
            root.style.setProperty('--mac-controls-width', width + 'px')
            root.style.setProperty('--mac-controls-height', height + 'px')
            root.toggleAttribute('data-mac-window', windowed)
            """, arguments: ["width": 78 / page.pageZoom, "height": 36 / page.pageZoom,
                             "windowed": windowed], in: nil, in: .defaultClient) { _ in }
    }

    func windowDidResize(_ notification: Notification) { reposition() }
    func windowDidBecomeKey(_ notification: Notification) { reposition() }
    func windowWillEnterFullScreen(_ notification: Notification) {
        nativeFullScreen = true
        syncHeader()
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        nativeFullScreen = false
        syncHeader()
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        nativeFullScreen = false
        syncHeader()
    }

    /// Only a real press in the top row can start a drag. WebKit confirms that
    /// it hit empty space, leaving controls, selections and the resize edge alone.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let top = frame.height - event.locationInWindow.y
            mouseDown = top >= 0 && top <= (page?.pageZoom ?? 1) * 60 ? event : nil
            canDrag = false
        } else if event.type == .leftMouseUp {
            canDrag = false
            if mouseDown?.clickCount != 2 { mouseDown = nil }
        } else if event.type == .leftMouseDragged, canDrag, let down = mouseDown {
            if NSEvent.pressedMouseButtons & 1 != 0 {
                mouseDown = nil
                canDrag = false
                performDrag(with: down)
            } else {
                // A remote pointer may deliver window-local drag events without
                // setting the global hardware button mask.
                let delta = event.locationInWindow
                let start = down.locationInWindow
                setFrameOrigin(NSPoint(x: frame.minX + delta.x - start.x, y: frame.minY + delta.y - start.y))
            }
            return
        }
        super.sendEvent(event)
    }

    func dragFromHeader() {
        guard let event = mouseDown, !nativeFullScreen, attachedSheet == nil,
              ProcessInfo.processInfo.systemUptime - event.timestamp < 0.5 else { return }
        if event.clickCount == 2 {
            mouseDown = nil
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": performMiniaturize(nil)
            case "None": break
            default: performZoom(nil)
            }
        } else {
            canDrag = true
        }
    }
}
