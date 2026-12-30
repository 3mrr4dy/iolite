import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers
import WebKit

/// Puts a picture you take from the screen beside the draft in the open chat, for you to look at
/// and send. Nothing is captured until you pick a window or screen in macOS's own chooser, which
/// lets this app see that choice alone, so it never asks for Screen Recording. One still is taken
/// and kept in memory until the page has it.
///
/// The picture goes only to the chat that was open when you started.
@MainActor
final class DraftIntake {
    enum Kind { case window, area }
    enum Outcome: Equatable { case added, cancelled, noChat, switchedChat, blocked, refused, tooLarge, failed }

    /// The still of what was picked, or `nil` when nothing was.
    typealias Capture = @MainActor (Kind) async throws -> CGImage?
    /// The part to keep, or `nil` to drop the picture.
    typealias Crop = @MainActor (CGImage) async -> CGImage?

    /// The longest side, as in the native app (App/macOS/ScreenGrabs.swift).
    nonisolated static let maxPixels = 2560
    /// `sizeLimit` for pictures in Web/src/model/chat/attachment.ts.
    nonisolated static let maxBytes = 25 * 1024 * 1024

    private weak var webView: WKWebView?
    private let show: () -> Void
    private let capture: Capture
    private let crop: Crop?
    private let byteLimit: Int
    private var task: Task<Void, Never>?

    /// Checks pass a synthetic `capture` and `crop`.
    init(
        webView: WKWebView, show: @escaping () -> Void, capture: Capture? = nil, crop: Crop? = nil,
        byteLimit: Int = DraftIntake.maxBytes
    ) {
        self.webView = webView
        self.show = show
        self.capture = capture ?? Self.systemCapture
        self.crop = crop
        self.byteLimit = byteLimit
    }

    /// From a menu. Starting again replaces a chooser that's still open.
    func start(_ kind: Kind, notice: @escaping (String, String) -> Void) {
        task?.cancel()
        task = Task { [weak self] in
            guard let outcome = await self?.take(kind), !Task.isCancelled else { return }
            if let (title, detail) = Self.words(for: outcome) {
                self?.show()
                notice(title, detail)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        ScreenPicker.shared.cancel()
    }

    func take(_ kind: Kind) async -> Outcome {
        guard let target = await run(Self.targetScript) as? String else {
            return Task.isCancelled ? .cancelled : .noChat
        }
        do {
            guard !Task.isCancelled, var image = try await capture(kind), !Task.isCancelled else { return .cancelled }
            show()
            if kind == .area {
                // Don't ask for an area that has nowhere to go.
                guard await run(Self.targetScript) as? String == target else { return .switchedChat }
                guard crop != nil || webView?.window?.attachedSheet == nil else { return .blocked }
                guard !Task.isCancelled, let part = await choosePart(of: image), !Task.isCancelled else { return .cancelled }
                image = part
            }
            let picture = image
            let png = await Task.detached(priority: .userInitiated) { Self.png(picture) }.value
            guard !Task.isCancelled else { return .cancelled }
            guard let png else { return .failed }
            guard png.count <= byteLimit else { return .tooLarge }
            let answer = await run(Self.attachScript, [
                "target": target, "data": png.base64EncodedString(), "name": Self.name(kind),
            ])
            switch answer as? String {
            case "added": return .added
            case "switched": return .switchedChat
            case "blocked": return .blocked
            case "refused": return .refused
            default: return .failed
            }
        } catch {
            return Task.isCancelled ? .cancelled : .failed
        }
    }

    private func choosePart(of image: CGImage) async -> CGImage? {
        if let crop { return await crop(image) }
        guard let window = webView?.window, window.attachedSheet == nil else { return nil }
        return await AreaSheet.choose(from: image, in: window)
    }

    private static func words(for outcome: Outcome) -> (String, String)? {
        switch outcome {
        case .added, .cancelled: nil
        case .noChat: ("Open a chat first", "The picture goes beside your draft in the open chat. Finish any edit and close anything over the chat, then try again.")
        case .switchedChat: ("The picture wasn’t added", "You left the chat it was for. Open that chat and capture it again.")
        case .blocked: ("The picture wasn’t added", "Something is open over the chat. Close it and capture again.")
        case .refused: ("The picture wasn’t added", "This chat doesn’t take files right now.")
        case .tooLarge: ("The picture is too large", "Pictures can be up to 25 MB. Choose a smaller area.")
        case .failed: ("Couldn’t capture that", "Nothing was added. Check that the window or screen is still there, then try again.")
        }
    }

    private static func name(_ kind: Kind) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "\(kind == .window ? "Window" : "Screen area") \(format.string(from: .now)).png"
    }

    /// Scaled to fit `maxPixels`, as PNG.
    nonisolated static func png(_ image: CGImage) -> Data? {
        let fit = min(1, Double(maxPixels) / Double(max(image.width, image.height, 1)))
        var output = image
        if fit < 1 {
            guard let context = CGContext(
                data: nil, width: max(1, Int(Double(image.width) * fit)), height: max(1, Int(Double(image.height) * fit)),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
            guard let scaled = context.makeImage() else { return nil }
            output = scaled
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, output, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Checks must never reach the real screen, even by a menu.
    private static func systemCapture(_ kind: Kind) async throws -> CGImage? {
        #if DESKTOP_CHECKS
        throw CocoaError(.featureUnsupported)
        #else
        guard !CommandLine.arguments.contains("--self-test") else { throw CocoaError(.featureUnsupported) }
        return try await ScreenPicker.shared.still(of: kind == .window ? .window : .display)
        #endif
    }

    private func run(_ script: String, _ arguments: [String: Any] = [:]) async -> Any? {
        guard let webView, let url = webView.url, DesktopOrigin.route(url) else { return nil }
        return try? await webView.callAsyncJavaScript(
            script, arguments: arguments, in: nil, contentWorld: .defaultClient)
    }

    // MARK: - Scripts

    /// The chat whose box is on screen. `MessageBox.tsx` sets `data-draft-target` while it takes files.
    private static let targetScript = MacMenus.findBox + """

        return findBox()?.dataset.draftTarget ?? null
        """

    /// Offered as a paste of a file, so it takes the same path as ⌘V (`usePastedFiles`). The check
    /// and the paste run in one go: the chat can't change between them.
    private static let attachScript = MacMenus.findBox + """

        const box = findBox()
        if (!box) return document.querySelector('textarea[data-typing-target]')?.dataset.draftTarget === target ? 'blocked' : 'switched'
        if (box.dataset.draftTarget !== target) return 'switched'
        const clipboardData = new DataTransfer()
        clipboardData.items.add(new File([Uint8Array.fromBase64(data)], name, { type: 'image/png' }))
        const paste = new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true })
        return box.dispatchEvent(paste) ? 'refused' : 'added'
        """
}

// MARK: - macOS's chooser

/// One pick, one still. The chooser is off again as soon as either is done.
@MainActor
private final class ScreenPicker: NSObject, SCContentSharingPickerObserver {
    static let shared = ScreenPicker()

    private struct Picked: @unchecked Sendable { let filter: SCContentFilter }
    private var waiting: CheckedContinuation<Picked?, Error>?

    func still(of style: SCShareableContentStyle) async throws -> CGImage? {
        cancel()
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = style == .window ? .singleWindow : .singleDisplay
        configuration.allowsChangingSelectedContent = false
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        // Not while a newer pick has it open.
        defer { if waiting == nil { close() } }
        let picked = try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            picker.present(using: style)
        }
        guard let picked, !Task.isCancelled else { return nil }

        let size = picked.filter.contentRect.size
        let scale = CGFloat(picked.filter.pointPixelScale)
        let still = SCStreamConfiguration()
        still.width = max(1, Int((size.width * scale).rounded()))
        still.height = max(1, Int((size.height * scale).rounded()))
        still.showsCursor = false
        still.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: picked.filter, configuration: still)
    }

    func cancel() {
        guard waiting != nil else { return }
        finish(.success(nil))
        close()
    }

    private func close() {
        SCContentSharingPicker.shared.remove(self)
        SCContentSharingPicker.shared.isActive = false
    }

    private func finish(_ result: Result<Picked?, Error>) {
        let continuation = waiting
        waiting = nil
        continuation?.resume(with: result)
    }

    nonisolated func contentSharingPicker(
        _ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?
    ) {
        let picked = Picked(filter: filter)
        Task { @MainActor in self.finish(.success(picked)) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.finish(.success(nil)) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in self.finish(.failure(error)) }
    }
}

// MARK: - The area

/// The picked screen, to drag out the part to keep. The rest never reaches the page.
@MainActor
private final class AreaSheet: NSObject {
    private let view: AreaView
    private let add = NSButton(title: "Add Whole Screen", target: nil, action: nil)
    private let sheet: NSWindow

    static func choose(from image: CGImage, in window: NSWindow) async -> CGImage? {
        let area = AreaSheet(image, fitting: window)
        let response = await window.beginSheet(area.sheet)
        guard response == .OK else { return nil }
        guard let pixels = area.view.pixels else { return image }
        return image.cropping(to: pixels)
    }

    private init(_ image: CGImage, fitting window: NSWindow) {
        let room = NSSize(width: max(360, window.frame.width - 100), height: max(240, window.frame.height - 180))
        let fit = min(room.width / CGFloat(image.width), room.height / CGFloat(image.height), 1)
        view = AreaView(image, size: NSSize(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit))
        sheet = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        super.init()
        sheet.isReleasedWhenClosed = false

        let hint = NSTextField(labelWithString: "Drag over the part to add to your draft.")
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(dismiss))
        cancel.keyEquivalent = "\u{1b}"
        add.target = self
        add.action = #selector(accept)
        add.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, add])
        let stack = NSStackView(views: [hint, view, buttons])
        stack.orientation = .vertical
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        view.changed = { [weak self] in
            self?.add.title = self?.view.pixels == nil ? "Add Whole Screen" : "Add Area"
        }
        sheet.contentView = stack
        sheet.setContentSize(stack.fittingSize)
    }

    @objc private func dismiss() { sheet.sheetParent?.endSheet(sheet, returnCode: .cancel) }
    @objc private func accept() { sheet.sheetParent?.endSheet(sheet, returnCode: .OK) }
}

@MainActor
private final class AreaView: NSView {
    var changed: () -> Void = {}
    private let image: CGImage
    private let picture: NSImage
    private var from: NSPoint?
    private var selection: NSRect?

    init(_ image: CGImage, size: NSSize) {
        self.image = image
        picture = NSImage(cgImage: image, size: size)
        super.init(frame: NSRect(origin: .zero, size: size))
        widthAnchor.constraint(equalToConstant: size.width).isActive = true
        heightAnchor.constraint(equalToConstant: size.height).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("The screen you picked")
    }

    required init?(coder: NSCoder) { nil }

    /// From the top left, as `CGImage.cropping(to:)` counts.
    override var isFlipped: Bool { true }

    var pixels: CGRect? {
        guard let selection else { return nil }
        let scale = CGFloat(image.width) / bounds.width
        return selection.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    override func mouseDown(with event: NSEvent) {
        from = convert(event.locationInWindow, from: nil)
        select(nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let from else { return }
        let to = convert(event.locationInWindow, from: nil)
        let drag = NSRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y))
            .intersection(bounds)
        // A click or a slip isn't an area.
        select(drag.width >= 4 && drag.height >= 4 ? drag : nil)
    }

    private func select(_ area: NSRect?) {
        selection = area
        needsDisplay = true
        changed()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        picture.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        guard let selection else { return }
        let shade = NSBezierPath(rect: bounds)
        shade.appendRect(selection)
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.45).setFill()
        shade.fill()
        NSColor.white.setStroke()
        NSBezierPath(rect: selection).stroke()
    }
}
