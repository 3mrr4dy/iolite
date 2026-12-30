import AppKit

/// A request cannot choose a local path or authorize itself. Native sheets
/// ask first, then show exactly what will be shared with the requesting chat.
@MainActor
final class MacTasks {
    typealias Completion = ([String: Any]) -> Void

    private weak var window: NSWindow?
    private weak var sheet: NSWindow?
    private var current: UUID?
    private var completion: Completion?
    private var deadline: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var recent: [String] = []

    init(window: NSWindow) {
        self.window = window
    }

    func review(_ request: [String: Any], completion: @escaping Completion) {
        guard let item = MacTaskRequest(request), !recent.contains(item.id) else {
            return completion(["ok": false, "error": "invalid_request"])
        }
        guard current == nil, availableWindow != nil else {
            return completion(["ok": false, "error": "mac_unavailable"])
        }
        let ticket = UUID()
        recent.append(item.id)
        if recent.count > 128 { recent.removeFirst() }
        current = ticket
        self.completion = completion
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, item.expires.timeIntervalSinceNow))) } catch { return }
            self?.finish(ticket, error: "expired")
        }
        work = Task { [weak self] in
            await self?.process(item, ticket: ticket)
        }
    }

    /// Call as the window closes, its page or chat changes, or the link goes away.
    func cancel() {
        if let ticket = current { finish(ticket, error: "cancelled") }
    }

    private var availableWindow: NSWindow? {
        guard let window, window.isVisible, !window.isMiniaturized, window.attachedSheet == nil else { return nil }
        return window
    }

    private func finish(_ ticket: UUID, error: String = "declined", output: String? = nil) {
        guard current == ticket else { return }
        current = nil
        deadline?.cancel()
        deadline = nil
        work?.cancel()
        work = nil
        if let sheet, let parent = sheet.sheetParent {
            if let picker = sheet as? NSOpenPanel {
                picker.cancel(nil)
            } else {
                parent.endSheet(sheet, returnCode: .cancel)
            }
        }
        sheet = nil
        let reply = completion
        completion = nil
        if let output { reply?(["ok": true, "output": output]) } else { reply?(["ok": false, "error": error]) }
    }

    private func valid(_ ticket: UUID, _ item: MacTaskRequest) -> Bool {
        guard current == ticket, !Task.isCancelled else { return false }
        if item.expires <= Date() {
            finish(ticket, error: "expired")
            return false
        }
        guard availableWindow != nil else {
            finish(ticket, error: "mac_unavailable")
            return false
        }
        return true
    }

    private func process(_ item: MacTaskRequest, ticket: UUID) async {
        guard valid(ticket, item), let window else { return }
        let action = item.action
        let panel = Self.approval(item)
        sheet = panel.window
        let consent = await panel.beginSheetModal(for: window)
        guard valid(ticket, item) else { return }
        guard consent == .alertSecondButtonReturn else { return finish(ticket) }

        var choice: URL?
        if action.command == nil {
            let picker = NSOpenPanel()
            picker.message = action.title
            picker.prompt = action.folder ? "Choose Folder" : "Choose File"
            picker.canChooseDirectories = action.folder
            picker.canChooseFiles = !action.folder
            picker.allowsMultipleSelection = false
            picker.canCreateDirectories = false
            picker.resolvesAliases = false
            picker.showsHiddenFiles = false
            sheet = picker
            let picked = await picker.beginSheetModal(for: window)
            guard valid(ticket, item) else { return }
            guard picked == .OK, let url = picker.url else { return finish(ticket) }
            choice = url
        }
        sheet = nil
        let report: String
        do {
            let selection = choice
            let read = Task.detached(priority: .userInitiated) {
                try action.run(chosen: selection)
            }
            report = try await withTaskCancellationHandler {
                try await read.value
            } onCancel: {
                read.cancel()
            }
        } catch {
            guard valid(ticket, item) else { return }
            let notice = NSAlert()
            notice.messageText = "Nothing was shared"
            notice.informativeText = (error as? MacTaskAction.Failure ?? .unavailable).rawValue
            notice.addButton(withTitle: "OK")
            sheet = notice.window
            _ = await notice.beginSheetModal(for: window)
            return finish(ticket, error: "read_failed")
        }

        guard valid(ticket, item) else { return }
        let review = Self.preview(action, output: report)
        sheet = review.window
        let decision = await review.beginSheetModal(for: window)
        guard valid(ticket, item) else { return }
        guard decision == .alertSecondButtonReturn else { return finish(ticket) }
        finish(ticket, output: report)
    }

    /// Returning to this window with the keyboard must never approve a request.
    private static func buttons(_ alert: NSAlert, allow: String) {
        let cancel = alert.addButton(withTitle: "Cancel")
        let accept = alert.addButton(withTitle: allow)
        cancel.keyEquivalent = "\u{1b}"
        accept.keyEquivalent = ""
        alert.window.defaultButtonCell = nil
    }

    private static func approval(_ item: MacTaskRequest) -> NSAlert {
        let alert = NSAlert()
        let action = item.action
        alert.messageText = action.title + "?"
        alert.informativeText =
            action.detail + "\n\nYou’ll see the result before deciding whether to share it with Hermes."
        let label = NSTextField(labelWithString: "Reason from Hermes")
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        label.textColor = .secondaryLabelColor
        let reason = textPanel(item.reason, label: "Reason from Hermes", height: 76, code: false)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: reason.frame.width, height: reason.frame.height + 24))
        label.frame = NSRect(x: 0, y: reason.frame.height + 4, width: reason.frame.width, height: 18)
        view.addSubview(label)
        view.addSubview(reason)
        alert.accessoryView = view
        buttons(alert, allow: action.command == nil ? "Choose…" : "Run Once")
        return alert
    }

    private static func preview(_ action: MacTaskAction, output: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Share this result with Hermes?"
        alert.informativeText =
            action.title + "\n\nReview the full text below. Share only if it’s safe to include in your conversation."
        alert.accessoryView = textPanel(output, label: "Text to share", height: 204, code: true)
        buttons(alert, allow: "Share Result")
        return alert
    }

    private static func textPanel(_ text: String, label: String, height: CGFloat, code: Bool) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: height))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 8
        scroll.layer?.masksToBounds = true
        let view = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        view.setAccessibilityLabel(label)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainerInset = NSSize(width: 7, height: 9)
        view.font = code ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 13)
        view.textColor = .labelColor
        view.backgroundColor = .textBackgroundColor
        view.string = text
        scroll.documentView = view
        return scroll
    }
}
