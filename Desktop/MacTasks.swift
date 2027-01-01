import AppKit

/// Local decisions belong to the paired Mac. The request only describes the work.
@MainActor
final class MacTasks {
    typealias Completion = ([String: Any]) -> Void

    var draftAction: (@MainActor ([String]) async throws -> String)?
    var commandChanged: ((String?) -> Void)?
    private var running: UUID? {
        didSet { if oldValue != running { commandChanged?(running?.uuidString) } }
    }
    func stopCommand(_ token: String) {
        guard let running, running == current, running.uuidString == token else { return }
        // Cancelling the in-flight call invalidates its XPC connection and ends its process group.
        finish(running, error: "cancelled")
    }
    private weak var window: NSWindow?
    private weak var sheet: NSWindow?
    /// One operation that sent no input because it needs the foreground. The conversation that asked
    /// for it shows the approval, and the answer comes back as a new request with this offer's ticket.
    private struct Offer {
        let action: MacTaskAction
        let arguments: [String]
        let scope: String?
        let target: NSRunningApplication
        let bundle: String
        /// How this Mac's own review of the operation ended, so it isn't asked for twice.
        let automatic: Bool
        let expires: ContinuousClock.Instant
    }
    /// Single use and never saved. Hermes waits five minutes for an answer by default.
    private static let offerLifetime: Duration = .seconds(900)
    private var offers: [String: Offer] = [:]
    /// The offer behind the running request, and what the owner chose.
    private var approved: (offer: Offer, choice: MacTaskRequest.Foreground.Choice)?
    var stillRequested: (@MainActor (String) async -> Bool)?
    private var current: UUID?
    private var completion: Completion?
    private var deadline: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var recent: [String] = []
    private var lastInspected: NSRunningApplication?
    let policy: MacPolicy
    var workspace: URL? {
        get { policy.verifiedFolder }
        set { if let newValue { policy.select(newValue) } else { policy.forget() } }
    }
    /// Identifies a command under review, so the bridge can notice when Hermes stops waiting for it.
    private(set) var activeCommand: String?

    init(window: NSWindow, policy: MacPolicy? = nil) {
        self.policy = policy ?? MacPolicy()
        self.policy.onChange = { [weak self] in
            self?.offers.removeAll()
            self?.cancel()
        }
        self.window = window
    }

    func review(_ request: [String: Any], completion: @escaping Completion) {
        if !policy.userAccount,
            ["mac_window", "mac_share_image"].contains(request["action"] as? String ?? "") || request["cwd"] != nil
                || ((request["action"] as? String)?.hasPrefix("project_") == true
                    && (request["arguments"] as? [String])?.first?.hasPrefix("/") == true)
        {
            return completion(["ok": false, "error": "policy_denied"])
        }
        if policy.settings.computerUse == .off,
            request["action"] as? String == "mac_window" ||
            (request["action"] as? String == "mac_app" && (request["arguments"] as? [String])?.first != "status") {
            return completion(["ok": false, "error": "computer_use_off"])
        }
        guard let item = MacTaskRequest(request, userAccount: policy.userAccount), !recent.contains(item.id) else {
            return completion(["ok": false, "error": "invalid_request"])
        }
        guard current == nil, availableWindow(for: item) != nil else {
            return completion(["ok": false, "error": "mac_unavailable"])
        }
        var answered: (offer: Offer, choice: MacTaskRequest.Foreground.Choice)?
        if let foreground = item.foreground {
            // Used up even when it doesn't match, so a ticket can't be tried against other operations.
            guard let offer = offers.removeValue(forKey: foreground.ticket), offer.action == item.action,
                  offer.arguments == item.requested, offer.scope == item.taskScope,
                  offer.expires > .now, !offer.target.isTerminated
            else { return completion(["ok": false, "error": "stale_reference"]) }
            answered = (offer, foreground.choice)
        }
        let ticket = UUID()
        approved = answered
        recent.append(item.id)
        if recent.count > 128 { recent.removeFirst() }
        current = ticket
        self.completion = completion
        activeCommand = item.command != nil || item.applicationArguments != nil ? item.id : nil
        expire(ticket, at: item.decideBy)
        work = Task { [weak self] in
            guard let self else { return }
            var item = item
            if item.action == .macApp, let args = item.applicationArguments, args[1].hasPrefix("name:") {
                guard policy.decision(.application, application: args) != .deny else {
                    return finish(ticket, error: "policy_denied")
                }
                if let approved {
                    // The owner agreed to this app. Don't look the name up again.
                    guard item.resolveApplication(approved.offer.bundle) else {
                        return finish(ticket, error: "stale_reference")
                    }
                    return await process(item, ticket: ticket)
                }
                // The sandbox cannot read Info.plist for closed apps in ~/Applications.
                // Ask the account helper for one ID, then apply all rules to that ID.
                let name = String(args[1].dropFirst(5))
                let id: String?
                if policy.userAccount {
                    let session = MacCommandSession(userAccount: true)
                    defer { session.close() }
                    id = try? await session.resolveApplication(name)
                } else {
                    id = MacApplications.resolve(name)
                }
                guard let id, item.resolveApplication(id) else {
                    return finish(ticket, error: "command_unavailable")
                }
            }
            await process(item, ticket: ticket)
        }
    }

    private func expire(_ ticket: UUID, at date: Date) {
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) } catch { return }
            self?.finish(ticket, error: "expired")
        }
    }

    /// Call as the window closes, its page or chat changes, or the link goes away.
    func cancel() {
        if let ticket = current { finish(ticket, error: "cancelled") }
    }

    private func availableWindow(for item: MacTaskRequest) -> NSWindow? {
        guard let window, window.attachedSheet == nil else { return nil }
        if window.isVisible && !window.isMiniaturized { return window }
        // Never start a review, picker, or command behind a minimized conversation.
        guard policy.background, window.isMiniaturized, !policy.settings.preview,
            let args = item.applicationArguments,
            policy.decision(item.action == .macWindow ? .window : .application, application: args) == .allow
        else { return nil }
        return window
    }

    private func finish(_ ticket: UUID, error: String = "declined", output: String? = nil, foreground: [String: String]? = nil) {
        guard current == ticket else { return }
        current = nil
        approved = nil
        activeCommand = nil
        running = nil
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
        if let output {
            reply?(["ok": true, "output": output])
        } else if let foreground {
            reply?(["ok": false, "error": "foreground_required", "foreground": foreground])
        } else {
            reply?(["ok": false, "error": error])
        }
    }

    private func valid(_ ticket: UUID, _ item: MacTaskRequest) -> Bool {
        guard current == ticket, !Task.isCancelled else { return false }
        if item.expires <= Date() {
            finish(ticket, error: "expired")
            return false
        }
        guard availableWindow(for: item) != nil else {
            finish(ticket, error: "mac_unavailable")
            return false
        }
        return true
    }

    private func process(_ item: MacTaskRequest, ticket: UUID) async {
        guard valid(ticket, item), let window else { return }
        let action = item.action
        let kind: MacPolicy.Kind
        if let file = item.project {
            kind = file.writes ? .write : .read
        } else if item.applicationArguments != nil {
            kind = action == .macWindow ? .window : .application
        } else if item.command != nil {
            kind = .command
        } else {
            kind = action.command == nil ? .read : .system
        }

        let decision = policy.decision(kind, application: item.applicationArguments)
        guard decision != .deny else { return finish(ticket, error: "policy_denied") }
        if let command = item.command { return await process(command, item, ticket: ticket, window: window) }

        let manual = item.project == nil && item.applicationArguments == nil && action.command == nil
        var choice: URL?
        var automatic = decision == .allow && !manual
        if let account = item.accountFile {
            choice = URL(fileURLWithPath: account.directory, isDirectory: true)
        } else if item.project != nil {
            if policy.verifiedFolder == nil {
                let picker = Self.workspacePicker("Choose the project for this request. You’ll review it next.")
                sheet = picker
                let picked = await picker.beginSheetModal(for: window)
                guard valid(ticket, item) else { return }
                guard picked == .OK, let url = picker.url else { return finish(ticket) }
                guard policy.select(url, duringRequest: true) else {
                    return finish(ticket, error: "workspace_unavailable")
                }
                automatic = false
            }
            guard let folder = policy.verifiedFolder else { return finish(ticket, error: "workspace_unavailable") }
            choice = folder
        }

        let background = policy.background
        let target: NSRunningApplication?
        if background, let args = item.applicationArguments, kind == .window || args[0] == "activate" {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: args[1]).filter { !$0.isTerminated }
            guard apps.count == 1 else { return finish(ticket, error: "window_unavailable") }
            target = apps[0]
        } else {
            target = kind == .window ? NSWorkspace.shared.frontmostApplication : nil
        }
        if kind == .window, target?.bundleIdentifier != item.applicationArguments?[1] {
            return finish(ticket, error: "window_unavailable")
        }
        if let approved {
            automatic = approved.offer.automatic
        } else if !automatic {
            let panel = approvalPanel(item, folder: choice)
            sheet = panel.window
            let consent = await panel.beginSheetModal(for: window)
            guard valid(ticket, item) else { return }
            let button = consent.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            if let args = item.applicationArguments, panel.buttons.indices.contains(button),
                let id = panel.buttons[button].identifier?.rawValue, id == "allowApp" || id == "denyApp"
            {
                policy.rememberApp(id == "allowApp" ? .allow : .deny, arguments: args)
                if id == "denyApp" { return finish(ticket, error: "policy_denied") }
                automatic = true
            } else if consent == .alertThirdButtonReturn && !manual && !policy.settings.preview {
                automatic = true
            } else if consent != .alertSecondButtonReturn {
                return finish(ticket)
            }
        }

        if manual {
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
        if item.project != nil { expire(ticket, at: item.expires) }
        let report: String
        do {
            if let args = item.applicationArguments {
                if action == .macWindow {
                    guard policy.userAccount, let target, !target.isTerminated else {
                        return finish(ticket, error: "window_unavailable")
                    }
                    // Restore only the app that was in front before the local review.
                    if !background, NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
                        _ = target.activate()
                        for _ in 0..<20 where !target.isActive { try await Task.sleep(for: .milliseconds(50)) }
                    }
                    guard valid(ticket, item) else { return }
                    guard background || target.isActive else { return finish(ticket, error: "window_unavailable") }
                    if args[1] == MacWindowActions.ownApp {
                        // This editor lives in our own WKWebView. A different process with the
                        // same bundle ID (for example a self-test) must never be its target.
                        guard target.processIdentifier == getpid(), window.isKeyWindow, let draftAction
                        else { return finish(ticket, error: "window_unavailable") }
                        let draft = try await draftAction(args)
                        if args[0] == "inspect" {
                            let session = MacCommandSession(userAccount: true)
                            defer { session.close() }
                            // The external AX tree can be unavailable while WebKit is updating.
                            // The app already knows which of its own draft controls is visible.
                            let inspection = try? await session.windowAction(args, targetPID: target.processIdentifier)
                            report = draft + "\n" + (inspection ?? "iolite chat. Only the composer is available.")
                        } else {
                            report = draft
                        }
                    } else {
                        let session = MacCommandSession(userAccount: true)
                        defer { session.close() }
                        // Keep the same local PID through approval, activation and delivery.
                        // Only local policy selects the delivery mode.
                        let pid = target.processIdentifier
                        if args[0] == "screenshot" || args[0] == "read_screen" {
                            guard CGPreflightScreenCaptureAccess() else {
                                return finish(ticket, error: "screen_recording_required")
                            }
                            let bounds: String?
                            do {
                                bounds = try await session.windowAction(args, targetPID: pid, background: background)
                            } catch MacCommandSession.Failure.window("accessibility_required") where !background && args[2] == "front" {
                                // Without an AX tree we cannot check private fields. Require a local
                                // image review, never downgrade an inspected or denied reference.
                                bounds = nil
                                automatic = false
                            }
                            guard valid(ticket, item), !target.isTerminated, background || target.isActive else { return finish(ticket, error: "window_unavailable") }
                            report = try await WindowSnapshot.take(bounds, target: target.processIdentifier, readText: args[0] == "read_screen", background: background)
                        } else {
                            let first: String
                            do {
                                first = try await session.windowAction(args, targetPID: pid, background: background)
                            } catch MacCommandSession.Failure.window("foreground_required") where background {
                                // Only this error guarantees that no input was posted. Keep the
                                // original win_ reference so a changed target cannot receive it.
                                session.close()
                                try await foreground(target, item: item, ticket: ticket, automatic: automatic)
                                let front = MacCommandSession(userAccount: true)
                                defer { front.close() }
                                first = try await front.windowAction(args, targetPID: pid)
                            }
                            // A newly attached native AX tree can finish setting up after the
                            // first client disconnects. Refresh from a second connection once
                            // per target, independent of how slow the initial inspection was.
                            if background, args[0] == "inspect", lastInspected != target,
                                target.executableURL?.lastPathComponent != "app_mode_loader" {
                                session.close()
                                try await Task.sleep(for: .milliseconds(180))
                                guard valid(ticket, item), !target.isTerminated else {
                                    return finish(ticket, error: "window_unavailable")
                                }
                                let refresh = MacCommandSession(userAccount: true)
                                defer { refresh.close() }
                                let updated = try await refresh.windowAction(args, targetPID: pid, background: background)
                                guard first.split(separator: "\n").prefix(2) == updated.split(separator: "\n").prefix(2)
                                else { return finish(ticket, error: "stale_reference") }
                                lastInspected = target
                                report = updated
                            } else {
                                report = first
                            }
                        }
                    }
                } else if background, args[0] == "activate", let target {
                    try await foreground(target, item: item, ticket: ticket, automatic: automatic)
                    report = args[1] + " is in front."
                } else {
                    report = try await MacApplications.run(args, background: background)
                }
            } else if let file = item.accountFile {
                guard policy.userAccount else { return finish(ticket, error: "policy_denied") }
                let session = MacCommandSession(userAccount: true)
                defer { session.close() }
                report = try await session.file(
                    action: action.rawValue, arguments: file.arguments, directory: file.directory)
            } else {
                let selection = choice
                if item.project != nil && policy.verifiedFolder != selection {
                    return finish(ticket, error: "workspace_unavailable")
                }
                let read = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    if let file = item.project, let selection { return try file.run(in: selection) }
                    return try action.run(chosen: selection)
                }
                report = try await withTaskCancellationHandler {
                    try await read.value
                } onCancel: {
                    read.cancel()
                }
            }
        } catch {
            guard valid(ticket, item) else { return }
            if let needed = error as? ForegroundNeeded { return finish(ticket, foreground: needed.offer) }
            if let refusal = error as? ForegroundFailure { return finish(ticket, error: refusal.rawValue) }
            if kind == .window {
                if case MacCommandSession.Failure.window(let code) = error,
                   let failure = MacWindowActions.Failure(rawValue: code) {
                    return finish(ticket, error: failure.rawValue)
                }
                return finish(ticket, error: "run_failed")
            }
            let appError = error as? MacApplications.Failure
            let failure: MacTaskAction.Failure
            if case MacCommandSession.Failure.file(let reason) = error {
                failure = MacTaskAction.Failure(rawValue: reason) ?? .unavailable
            } else {
                failure = error as? MacTaskAction.Failure ?? .unavailable
            }
            if !automatic { await notify(appError?.rawValue ?? failure.rawValue, window: window) }
            if appError == .notFrontmost { return finish(ticket, error: "window_unavailable") }
            if appError == .notFound || appError == .notRunning { return finish(ticket, error: "command_unavailable") }
            return finish(ticket, error: appError != nil || kind == .write ? "run_failed" : "read_failed")
        }
        guard valid(ticket, item) else { return }
        if automatic && !policy.settings.preview { return finish(ticket, output: report) }
        await share(
            report, title: action.title,
            refusal: kind == .write || kind == .application || kind == .window ? "result_withheld" : "declined",
            item, ticket: ticket, window: window)
    }

    private enum ForegroundFailure: String, Error {
        case cancelled, denied = "policy_denied", unavailable = "window_unavailable"
    }

    /// Thrown before anything was sent, so the same operation can run once its owner agrees.
    private struct ForegroundNeeded: Error { let offer: [String: String] }

    /// Bring `target` forward if a saved grant or the owner's answer to this very operation allows it.
    /// Otherwise offer the operation to the conversation. This Mac shows no question of its own.
    private func foreground(
        _ target: NSRunningApplication, item: MacTaskRequest, ticket: UUID, automatic: Bool
    ) async throws {
        guard let args = item.applicationArguments, let id = target.bundleIdentifier, id == args[1],
              id != MacWindowActions.ownApp, !target.isTerminated else { throw ForegroundFailure.unavailable }
        func permitted() -> Bool {
            policy.background && policy.decision(.application, application: ["activate", id]) != .deny
        }
        guard valid(ticket, item), permitted() else { throw ForegroundFailure.denied }
        let answer = approved
        if let answer {
            guard answer.offer.target.processIdentifier == target.processIdentifier, answer.offer.bundle == id
            else { throw ForegroundFailure.unavailable }
        } else if !policy.allowsForeground(id, scope: item.taskScope) {
            throw ForegroundNeeded(offer: offer(item, target: target, bundle: id, automatic: automatic))
        }
        if let stillRequested, !(await stillRequested(item.id)) { throw ForegroundFailure.cancelled }
        guard valid(ticket, item), permitted(), !target.isTerminated else { throw ForegroundFailure.cancelled }
        switch answer?.choice {
        case .task: if let scope = item.taskScope { policy.allowForegroundForTask(scope) }
        case .always: policy.rememberForeground(id)
        case .once, nil: break
        }
        let reference = item.action == .macWindow && args.count > 2 && args[2].hasPrefix("win_") ? args[2] : ""
        try await raise(target, id, reference: reference)
        guard valid(ticket, item), permitted(), !target.isTerminated, Self.isFront(target)
        else { throw ForegroundFailure.unavailable }
    }

    private func offer(
        _ item: MacTaskRequest, target: NSRunningApplication, bundle: String, automatic: Bool
    ) -> [String: String] {
        offers = offers.filter { $0.value.expires > .now }
        if offers.count >= 16, let oldest = offers.min(by: { $0.value.expires < $1.value.expires }) {
            offers.removeValue(forKey: oldest.key)
        }
        let ticket = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        offers[ticket] = Offer(
            action: item.action, arguments: item.requested, scope: item.taskScope, target: target, bundle: bundle,
            automatic: automatic, expires: .now + Self.offerLifetime)
        return ["app": Self.displayName(target.localizedName, bundle: bundle), "bundle": bundle, "ticket": ticket]
    }

    /// An app picks its own name. Some hold invisible marks, and none may break out of the card's quotes.
    static func displayName(_ name: String?, bundle: String) -> String {
        if bundle == Bundle.main.bundleIdentifier, let product = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
           product == "iolite" { return product }
        let hidden: Set<Unicode.GeneralCategory> = [.control, .format, .surrogate, .lineSeparator, .paragraphSeparator]
        let scalars = (name ?? "").unicodeScalars.filter { !hidden.contains($0.properties.generalCategory) && !"“”".unicodeScalars.contains($0) }
        let plain = String(String.UnicodeScalarView(scalars.prefix(80))).trimmingCharacters(in: .whitespaces)
        return plain.isEmpty || MacTaskText.hasCredential(plain) ? String(bundle.prefix(80)) : plain
    }

    private static func isFront(_ app: NSRunningApplication) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    /// An approval can arrive from another device while iolite is in the background.
    /// A changed target ends this attempt before the application fallback.
    private func raise(_ target: NSRunningApplication, _ id: String, reference: String) async throws {
        guard !Self.isFront(target) || !reference.isEmpty else { return }
        let session = MacCommandSession(userAccount: true)
        defer { session.close() }
        let raised: Bool
        do { raised = try await session.bringForward(target.processIdentifier, id, window: reference) }
        catch {
            guard reference.isEmpty else { throw error }
            raised = false
        }
        if raised || Self.isFront(target) {
            for _ in 0..<20 {
                if Self.isFront(target) { return try await Task.sleep(for: .milliseconds(120)) }
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        try Task.checkCancellation()
        do { _ = try await MacApplications.bringForward(target, id) } catch { throw ForegroundFailure.unavailable }
        for _ in 0..<20 where !Self.isFront(target) { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(120))
    }

    private func share(
        _ report: String, title: String, refusal: String, _ item: MacTaskRequest, ticket: UUID, window: NSWindow
    ) async {
        let review: NSAlert
        if item.action == .shareImage || item.applicationArguments?.first == "screenshot" {
            guard let data = Data(base64Encoded: report), let image = NSImage(data: data)
            else { return finish(ticket, error: "read_failed") }
            review = NSAlert()
            review.messageText = "Share this image in your chat?"
            review.informativeText = item.action == .shareImage ? item.action.detail : "Only this window will be shared."
            let view = NSImageView(frame: NSRect(x: 0, y: 0, width: 380, height: 260))
            view.imageScaling = .scaleProportionallyDown
            view.image = image
            review.accessoryView = view
            Self.buttons(review, allow: "Share Image")
        } else {
            review = Self.preview(title, output: report)
        }
        sheet = review.window
        let decision = await review.beginSheetModal(for: window)
        guard valid(ticket, item) else { return }
        guard decision == .alertSecondButtonReturn else { return finish(ticket, error: refusal) }
        finish(ticket, output: report)
    }

    private func notify(_ text: String, window: NSWindow) async {
        let notice = NSAlert()
        notice.messageText = "Nothing was shared"
        notice.informativeText = text
        notice.addButton(withTitle: "OK")
        sheet = notice.window
        _ = await notice.beginSheetModal(for: window)
    }

    private func process(_ command: MacCommand, _ item: MacTaskRequest, ticket: UUID, window: NSWindow) async {
        guard command.userAccount == policy.userAccount else { return finish(ticket, error: "policy_denied") }
        let session = MacCommandSession(userAccount: command.userAccount)
        // App Nap would delay the check-ins that keep this command alive.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Reviewing a command")
        defer {
            session.close()
            ProcessInfo.processInfo.endActivity(activity)
        }
        let tool: String
        do { tool = try await session.resolve(command) } catch {
            guard valid(ticket, item) else { return }
            if policy.decision(.command) == .allow { return finish(ticket, error: "command_unavailable") }
            await notify(
                "“\(command.arguments[0])” isn’t available to commands on this Mac. Nothing ran.", window: window)
            return finish(ticket, error: "command_unavailable")
        }
        var folder = item.workingDirectory ?? workspace
        var automatic = false
        while true {
            guard valid(ticket, item) else { return }
            let needsReview = folder == nil
            if folder == nil {
                let picker = Self.workspacePicker(
                    "Choose a project for “\(command.arguments[0])”. You’ll review the command next.")
                sheet = picker
                let picked = await picker.beginSheetModal(for: window)
                guard valid(ticket, item) else { return }
                guard picked == .OK, let url = picker.url else { return finish(ticket) }
                guard policy.select(url, duringRequest: true) else {
                    return finish(ticket, error: "workspace_unavailable")
                }
                folder = workspace
            }
            guard let chosen = folder, let key = policy.commandKey(command, tool: tool, directory: chosen.path) else {
                return finish(ticket, error: "workspace_unavailable")
            }
            let decision = policy.decision(.command, commandKey: key)
            if decision == .deny { return finish(ticket, error: "policy_denied") }
            if decision == .allow && !needsReview { automatic = true; break }
            let panel = Self.approval(command, tool: tool, folder: chosen, reason: item.reason)
            let remember = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 380, height: 28))
            remember.addItems(withTitles: [
                "Once · Review output",
                policy.settings.preview
                    ? "Always run this command · Review output" : "Always run this command & share output",
                "Never run this command here",
            ])
            if !policy.settings.preview { remember.addItem(withTitle: "Once · Run & share output") }
            if let content = panel.accessoryView {
                content.setFrameSize(NSSize(width: 380, height: content.frame.height + 38))
                for view in content.subviews { view.frame.origin.y += 38 }
                content.addSubview(remember)
            }
            panel.buttons[1].title = "Apply"
            sheet = panel.window
            let answer = await panel.beginSheetModal(for: window)
            guard valid(ticket, item) else { return }
            if !command.userAccount && answer == .alertThirdButtonReturn { folder = nil; continue }
            guard answer == .alertSecondButtonReturn else { return finish(ticket) }
            guard key == policy.commandKey(command, tool: tool, directory: chosen.path) else {
                return finish(ticket, error: "workspace_unavailable")
            }
            switch remember.indexOfSelectedItem {
            case 1: policy.remember(.allow, for: key); automatic = true
            case 2: policy.remember(.deny, for: key); return finish(ticket, error: "policy_denied")
            case 3: automatic = true
            default: break
            }
            break
        }
        guard let folder else { return finish(ticket) }
        expire(ticket, at: item.expires)

        // A running process is not an approval sheet. Keep focus in the chat.
        sheet = nil
        let progress = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, self.current == ticket, !Task.isCancelled else { return }
            self.running = ticket
        }
        let result = try? await session.run(command, tool: tool, in: folder)
        progress.cancel()
        if running == ticket { running = nil }
        guard valid(ticket, item) else { return }
        guard let result else {
            if automatic { return finish(ticket, error: "run_failed") }
            await notify(
                "This Mac couldn’t run the command, or lost track of it. Check the folder before trying again.",
                window: window)
            return finish(ticket, error: "run_failed")
        }
        if automatic && !policy.settings.preview { return finish(ticket, output: result.report) }
        await share(
            result.report, title: "\(command.arguments[0]) in \(folder.lastPathComponent)", refusal: "result_withheld",
            item, ticket: ticket, window: window)
    }

    /// Returning to this window with the keyboard must never approve a request.
    private static func buttons(_ alert: NSAlert, allow: String) {
        let cancel = alert.addButton(withTitle: "Cancel")
        let accept = alert.addButton(withTitle: allow)
        cancel.keyEquivalent = "\u{1b}"
        accept.keyEquivalent = ""
        alert.window.defaultButtonCell = nil
    }

    private func approvalPanel(_ item: MacTaskRequest, folder: URL?) -> NSAlert {
        let alert = NSAlert()
        let action = item.action
        alert.messageText = action.title + "?"
        alert.informativeText = action.detail
        var lines: [(String, String, CGFloat, Bool)] = []
        if let file = item.project, let folder {
            if item.accountFile != nil {
                alert.messageText = action.title.replacingOccurrences(of: "in your project", with: "on this Mac") + "?"
                alert.informativeText = action == .shareImage ? action.detail
                    : "Runs as your Mac user. The path is relative to the folder shown below."
            }
            lines.append((item.accountFile == nil ? "Project" : "Mac account · Folder", folder.path, 44, true))
            lines.append(("Requested action", file.review, file.writes ? 160 : 70, true))
        }
        if let args = item.applicationArguments {
            if action == .macWindow {
                switch args[0] {
                case "press_sequence": alert.messageText = "Read this window and press these buttons in order?"
                case "inspect": alert.messageText = "Read the front window?"
                case "press": alert.messageText = "Press a control in the front window?"
                case "set_text": alert.messageText = "Replace the text in this field?"
                case "type": alert.messageText = "Type in the focused app?"
                case "key": alert.messageText = "Send a keyboard shortcut?"
                case "read_screen": alert.messageText = "Read text in this window using on-device text recognition?"
                case "screenshot": alert.messageText = "Share a screenshot of the front window?"
                default: alert.messageText = "Use the pointer in the front window?"
                }
                if policy.background {
                    alert.messageText = alert.messageText.replacingOccurrences(of: "the front window", with: "the background window")
                        .replacingOccurrences(of: "the focused app", with: "the background app")
                }
                alert.informativeText = "Visible window text may be shared with Hermes. A saved decision applies to this operation in this app."
            }
            if args[0] == "press_sequence",
                let labels = try? JSONDecoder().decode([String].self, from: Data(args[3].utf8)) {
                alert.informativeText = "This will read the window between presses. Stopping does not undo earlier steps."
                lines.append(("App and buttons", args[1] + "\n" + labels.joined(separator: " → "), 110, true))
            } else {
                lines.append(("Operation and app", args.joined(separator: "\n"), args.count > 2 ? 110 : 60, true))
            }
        }
        lines.append(("Reason from Hermes", item.reason, 76, false))
        alert.accessoryView = Self.sections(lines)
        let manual = item.project == nil && item.applicationArguments == nil && action.command == nil
        Self.buttons(alert, allow: manual ? "Choose…" : "Run & Review Result")
        if !manual && !policy.settings.preview {
            alert.addButton(withTitle: "Run & Share with Hermes").keyEquivalent = ""
        }
        if let arguments = item.applicationArguments, arguments.first != "press_sequence" {
            for (choice, id) in [
                (policy.settings.preview ? "Always Run & Review" : "Always Run & Share", "allowApp"),
                ("Never Allow This Operation", "denyApp"),
            ] {
                let button = alert.addButton(withTitle: choice)
                button.identifier = NSUserInterfaceItemIdentifier(id)
                button.keyEquivalent = ""
            }
        }
        return alert
    }

    private static func workspacePicker(_ message: String) -> NSOpenPanel {
        let picker = NSOpenPanel()
        picker.message = message
        picker.prompt = "Choose Folder"
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.canCreateDirectories = false
        picker.showsHiddenFiles = false
        return picker
    }

    private static func approval(_ command: MacCommand, tool: String, folder: URL, reason: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Run this command on your Mac?"
        alert.informativeText =
            "It can read, change or delete anything in this folder. It runs without network access, for up to "
            + "\(command.timeout) seconds. Saved choices match this folder, command, arguments and time limit. Scripts can change between runs."
        if command.userAccount {
            alert.messageText = "Run as your Mac user?"
            alert.informativeText =
                "This command has network access and can change files outside its working folder. The limit is \(command.timeout) seconds. Saved decisions match this folder, executable, arguments and time limit."
        }
        alert.accessoryView = sections([
            ("Command and arguments, one per line", command.review(tool: tool), 118, true),
            ("Folder", folder.path, 44, true),
            ("Reason from Hermes", reason, 60, false),
        ])
        buttons(alert, allow: "Run Once")
        if !command.userAccount { alert.addButton(withTitle: "Change Folder…").keyEquivalent = "" }
        return alert
    }

    private static func sections(_ items: [(label: String, text: String, height: CGFloat, code: Bool)]) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 0))
        var top: CGFloat = 0
        for item in items.reversed() {
            let panel = textPanel(item.text, label: item.label, height: item.height, code: item.code)
            panel.setFrameOrigin(NSPoint(x: 0, y: top))
            let label = NSTextField(labelWithString: item.label)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.frame = NSRect(x: 0, y: top + item.height + 4, width: 380, height: 18)
            view.addSubview(panel)
            view.addSubview(label)
            top += item.height + 30
        }
        view.setFrameSize(NSSize(width: 380, height: top - 6))
        return view
    }

    private static func preview(_ title: String, output: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Share this result with Hermes?"
        alert.informativeText =
            title + "\n\nReview the full text below. Share only if it’s safe to include in your conversation."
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
        // Quoted arguments and output keep their order even when they contain right-to-left text.
        if code { view.baseWritingDirection = .leftToRight }
        scroll.documentView = view
        return scroll
    }
}
