#if MAC_TASK_CHECKS
    import AppKit

    /// A standalone, sandboxed target with no gateway, UI bridge or real conversation.
    @main
    enum MacTaskChecks {
        /// `main` stays synchronous: `NSApplication.run` inside an async main would
        /// occupy the main queue that every sheet and task below needs.
        @MainActor static func main() {
            let app = NSApplication.shared
            // Even the default permission checks need a visible window behind the active app.
            // A prohibited application cannot reliably order that window.
            app.setActivationPolicy(.accessory)
            let limit = DispatchTime.now() + 120
            DispatchQueue.global().asyncAfter(deadline: limit) {
                print("FAILED the checks did not finish in two minutes")
                fflush(stdout)
                exit(1)
            }
            Task { @MainActor in
                do {
                    try await checks()
                    fflush(stdout)
                    exit(0)
                } catch {
                    print("FAILED", error)
                    fflush(stdout)
                    exit(1)
                }
            }
            app.run()
        }

        @MainActor static func checks() async throws {
            if CommandLine.arguments.contains("--probe-foreground") { return try await foreground() }
            let request: [String: Any] = [
                "id": "T_1.2-3", "action": "read_file", "arguments": [String](), "reason": "راجع الملف المختار",
            ]
            let now = Date()
            precondition(MacTaskRequest(request, now: now)?.expires == now.addingTimeInterval(90))
            let changes: [[String: Any]] = [
                ["id": ""], ["id": "bad/id"], ["id": 123], ["id": String(repeating: "a", count: 129)],
                ["action": "shell"], ["action": "git_status"], ["arguments": ["path"]], ["arguments": "/tmp/file"],
                ["path": "/tmp/file"], ["reason": " "], ["reason": "looks valid\nline 2"], ["reason": "bad\u{202E}"],
                ["expiresAt": now.timeIntervalSince1970 - 1], ["expiresAt": false], ["expiresAt": "soon"],
            ]
            for change in changes {
                precondition(MacTaskRequest(request.merging(change, uniquingKeysWith: { _, next in next })) == nil)
            }
            for field in request.keys { precondition(MacTaskRequest(request.filter { $0.key != field }) == nil) }
            accountRequests()
            try await foreground()
            try fixtures()
            requests()
            projectRequests()
            applicationRequests()
            try projectFiles()
            print("PASS project files stay inside the folder and never overwrite blindly")
            reports()
            if let flag = CommandLine.arguments.firstIndex(of: "--abandon") {
                try await abandon(CommandLine.arguments[flag + 1])
            }
            try recognition()
            try await commands()
            print("PASS commands in the isolated helper")
            if CommandLine.arguments.contains("--probe-utilities") {
                for action in MacTaskAction.allCases where action.command != nil {
                    let output = try action.run(chosen: nil)
                    precondition(!output.isEmpty && output.utf8.count < MacTaskAction.byteLimit)
                    switch action {
                    case .machineInfo: precondition(output.contains("ProductVersion:"))
                    case .diskSpace: precondition(output.contains("Filesystem") && output.contains("/"))
                    case .memoryInfo: precondition(output.contains("Pages"))
                    default: break
                    }
                    print(action.rawValue, "OK")
                }
            }
            print("PASS Mac task validation and bounded reads")
            if CommandLine.arguments.contains("--probe-approval") {
                precondition(CommandLine.arguments.contains("--probe-utilities"))
                try await sheets()
                print("PASS native sheet approvals, declines and invalidation")
            }
        }

        /// Offers to the conversation and, with --probe-foreground, real activation, with a temporary account and only this
        /// test application's own window. No pairing or input events.
        @MainActor static func foreground() async throws {
            let app = ProcessInfo.processInfo.environment["IOLITE_TARGET_FIXTURE"] ?? Bundle.main.bundleIdentifier!
            let scope = String(repeating: "a", count: 32)
            let other = String(repeating: "b", count: 32)
            let request: [String: Any] = [
                "id": "test", "action": "mac_app", "arguments": ["activate",app],
                "reason": "Bring this temporary test window forward.", "taskScope":scope
            ]
            precondition(MacTaskRequest(request, userAccount: true)?.taskScope == scope)
            for invalid in ["short", String(repeating:"Z",count:32), " " + scope] {
                precondition(MacTaskRequest(request.merging(["taskScope":invalid]) { _,b in b }, userAccount:true) == nil)
            }
            precondition(MacTaskRequest(["action":"machine_info","arguments":[String](),"id":"check",
                                         "reason":"Read","taskScope":scope],userAccount:true) == nil)
            let policy = MacPolicy()
            policy.useAccount(.allow)
            policy.change { $0.computerUse = .background }
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:650,height:410),styleMask:.titled,
                                  backing:.buffered,defer:false)
            window.center()
            window.title = "iolite · isolated permission test"
            window.orderBack(nil)
            // Mimic an answer from another device while another program is active.
            if NSApp.isActive { NSApp.hide(nil) }
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            let tasks = MacTasks(window:window,policy:policy)
            var waiting = true
            tasks.stillRequested = { _ in waiting }
            func send(_ token: String, _ answer: [String:String]? = nil, args: [String]? = nil) async throws -> [String:Any] {
                var response: [String:Any]?
                var event = request
                event["taskScope"] = token
                event["id"] = UUID().uuidString
                if let args { event["arguments"] = args }
                if let answer { event["foreground"] = answer }
                tasks.review(event) { result in precondition(response == nil); response = result }
                for _ in 0..<400 where response == nil { try await Task.sleep(for:.milliseconds(20)) }
                guard let response else { throw Check.missingResult }
                return response
            }
            /// The ticket of a fresh offer: nothing was sent and nothing came forward.
            func offered(_ token: String) async throws -> String {
                let reply = try await send(token)
                guard reply["error"] as? String == "foreground_required", let offer = reply["foreground"] as? [String:String],
                      offer["bundle"] == app, offer["app"]?.isEmpty == false, let ticket = offer["ticket"]
                else { print("Foreground probe",reply); throw Check.wrongResult }
                return ticket
            }
            func expect(_ reply: [String:Any], _ error: String?) throws {
                guard reply["error"] as? String == error, reply["ok"] as? Bool == (error == nil), reply["foreground"] == nil
                else { print("Foreground probe",reply); throw Check.wrongResult }
            }
            // Everything the owner didn't agree to. None of it activates anything.
            let first = try await offered(scope)
            try expect(try await send(scope,["ticket":first,"choice":"once"],args:["activate","test.other"]),"stale_reference")
            try expect(try await send(scope,["ticket":first,"choice":"once"]),"stale_reference")
            let moved = try await offered(scope)
            try expect(try await send(other,["ticket":moved,"choice":"always"]),"stale_reference")
            try expect(try await send(scope,["ticket":other,"choice":"always"]),"stale_reference")
            for bad in [["ticket":"x","choice":"once"],["ticket":other,"choice":"deny"],["ticket":other]] {
                try expect(try await send(scope,bad),"invalid_request")
            }
            waiting = false
            let late = try await offered(scope)
            try expect(try await send(scope,["ticket":late,"choice":"always"]),"cancelled")
            waiting = true
            precondition(!policy.allowsForeground(app,scope:scope))
            let revoked = try await offered(scope)
            policy.change { $0.reviewChanges = false }
            try expect(try await send(scope,["ticket":revoked,"choice":"once"]),"stale_reference")
            let off = try await offered(scope)
            policy.change { $0.computerUse = .off }
            try expect(try await send(scope,["ticket":off,"choice":"once"]),"computer_use_off")
            policy.change { $0.computerUse = .background }
            precondition(MacTasks.displayName("\u{200E}WhatsApp",bundle:app) == "WhatsApp")
            precondition(MacTasks.displayName("“\n”",bundle:app) == app)
            print("PASS foreground offers: one use, exact operation, task, lease, policy change and Off")
            guard CommandLine.arguments.contains("--probe-foreground") else { return }

            precondition(!NSApp.isActive)
            try expect(try await send(scope,["ticket":try await offered(scope),"choice":"once"]),nil)
            precondition(NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app)
            precondition(!policy.allowsForeground(app,scope:scope))
            try expect(try await send(scope,["ticket":try await offered(scope),"choice":"task"]),nil)
            try expect(try await send(scope),nil)
            precondition(policy.allowsForeground("test.other",scope:scope))
            precondition(!policy.allowsForeground(app,scope:other) && !policy.allowsForeground(app,scope:nil))
            try expect(try await send(other,["ticket":try await offered(other),"choice":"always"]),nil)
            try expect(try await send(other),nil)
            precondition(policy.allowsForeground(app,scope:nil) && !policy.allowsForeground("test.other",scope:other))
            policy.change { $0.appRules.removeValue(forKey:"foreground " + app) }
            precondition(!policy.allowsForeground(app,scope:scope))
            policy.change { $0.computerUse = .off }
            try expect(try await send(other),"computer_use_off")
            let suite = "iolite.qa." + UUID().uuidString
            let store = UserDefaults(suiteName:suite)!
            defer { store.removePersistentDomain(forName:suite) }
            let saved = MacPolicy(pair:"A",defaults:store)
            saved.useAccount(.allow)
            saved.change { $0.computerUse = .background }
            saved.rememberForeground(app)
            saved.allowForegroundForTask(scope)
            let resumed = MacPolicy(pair:"A",defaults:store)
            precondition(resumed.allowsForeground(app,scope:nil))
            precondition(!resumed.allowsForeground("test.other",scope:scope))
            precondition(!MacPolicy(pair:"B",defaults:store).allowsForeground(app,scope:nil))
            print("PASS once, task reuse, task isolation, always, removal and Off")
        }

        @MainActor static func recognition() throws {
            let frame = NSRect(x: 0, y: 0, width: 820, height: 300)
            let image = NSImage(size: frame.size, flipped: false) { _ in
                NSColor.white.setFill()
                frame.fill()
                let style: [NSAttributedString.Key: Any] = [
                    .foregroundColor: NSColor.black, .font: NSFont.systemFont(ofSize: 36)]
                ("Open Library" as NSString).draw(at: NSPoint(x: 40, y: 211), withAttributes: style)
                ("Password" as NSString).draw(at: NSPoint(x: 40, y: 80), withAttributes: style)
                return true
            }
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw Check.wrongResult }
            let labels = try WindowSnapshot.text(in: cg)
            guard labels.contains("Open Library"), !labels.lowercased().contains("password"),
                let row = labels.split(separator: "\n").first(where: { $0.contains("Open Library") }),
                let y = Int(row.dropFirst().prefix(while: { $0 != ")" }).split(separator: ",").last!),
                y > 0, y < cg.height / 2 else { throw Check.wrongResult }
            let ocr = ["read_screen", "com.example.Fixture", "win_0123456789abcdef"]
            let access = MacPolicy()
            access.useAccount(.allow)
            precondition(MacWindowActions.valid(ocr) && !MacWindowActions.valid(["read_screen", ocr[1], "front"]))
            precondition(access.decision(.window, application: ocr) == .allow)
            let batch = ["press_sequence", ocr[1], "current", #"["A","B"]"#]
            precondition(access.decision(.window, application: batch) == .allow)
            access.change { $0.appRules["inspect " + ocr[1]] = .ask }
            precondition(access.decision(.window, application: batch) == .ask)
            access.change { $0.appRules["press " + ocr[1]] = .deny }
            precondition(access.decision(.window, application: batch) == .deny)
            access.change { $0.appRules = [:] }
            access.rememberApp(.deny, arguments: ["screenshot", ocr[1], "front"])
            precondition(access.decision(.window, application: ocr) == .deny)
            precondition(access.settings.computerUse == .foreground)
            access.change { $0.computerUse = .off }
            precondition(access.decision(.window, application: ["inspect", ocr[1]]) == .deny)
            precondition(access.decision(.application, application: ["activate", ocr[1]]) == .deny)
            precondition(access.decision(.application, application: ["status", ocr[1]]) == .allow)
            precondition(access.decision(.command) == .allow)
            access.change { $0.computerUse = .background }
            let plist = try PropertyListEncoder().encode(access.settings)
            let restored = try PropertyListDecoder().decode(MacPolicy.Settings.self, from: plist)
            precondition(restored.computerUse == .background)
            precondition(access.background)
            print("PASS local text recognition, coordinates, redaction, capture policy and modes")
        }

        enum Check: Error { case missingSheet, missingResult, wrongResult }
        @MainActor static func sheets() async throws {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 750), styleMask: .titled,
                backing: .buffered, defer: false)
            window.ignoresMouseEvents = true
            window.alphaValue = 0
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            let tasks = MacTasks(window: window)
            var replies: [[String: Any]] = []
            var stage = ""
            func begin(_ id: String, _ action: String = "machine_info") {
                stage = id
                tasks.review(["id": id, "action": action, "arguments": [String](), "reason": "Example"]) {
                    replies.append($0)
                }
            }
            func command(_ id: String, _ arguments: [String]) {
                stage = id
                tasks.review([
                    "id": id, "action": "run_command", "arguments": arguments, "reason": "Example", "timeout": 20,
                ]) { replies.append($0) }
            }
            func reply() async throws -> [String: Any] {
                for _ in 0..<200 {
                    if let first = replies.first {
                        guard replies.count == 1 else { throw Check.wrongResult }
                        replies.removeAll()
                        return first
                    }
                    try await Task.sleep(for: .milliseconds(25))
                }
                throw Check.missingResult
            }
            func respond(_ response: NSApplication.ModalResponse) async throws {
                for _ in 0..<120 {
                    if let sheet = window.attachedSheet {
                        try await Task.sleep(for: .milliseconds(300))
                        window.endSheet(sheet, returnCode: response)
                        try await Task.sleep(for: .milliseconds(400))
                        return
                    }
                    try await Task.sleep(for: .milliseconds(25))
                }
                print(
                    "No sheet for", stage, "visible", window.isVisible,
                    "result", replies.first?["error"] as? String ?? "pending")
                throw Check.missingSheet
            }
            func result(_ allowed: Bool) async throws {
                for _ in 0..<120 {
                    if let reply = replies.first {
                        guard replies.count == 1, reply["ok"] as? Bool == allowed,
                            ((reply["output"] as? String)?.contains("ProductVersion:") == true) == allowed
                        else { throw Check.wrongResult }
                        replies.removeAll()
                        return
                    }
                    try await Task.sleep(for: .milliseconds(25))
                }
                throw Check.missingResult
            }
            begin("first")
            try await respond(.alertFirstButtonReturn)
            try await result(false)
            begin("first")
            try await result(false)
            begin("preview")
            try await respond(.alertSecondButtonReturn)
            try await respond(.alertFirstButtonReturn)
            try await result(false)
            begin("share")
            try await respond(.alertSecondButtonReturn)
            try await respond(.alertSecondButtonReturn)
            try await result(true)
            begin("withdrawn")
            try await Task.sleep(for: .milliseconds(300))
            tasks.cancel()
            try await result(false)
            try await Task.sleep(for: .milliseconds(400))
            precondition(replies.isEmpty && window.attachedSheet == nil)

            let folder = try scratch()
            defer { try? FileManager.default.removeItem(at: folder) }
            let made = folder.appendingPathComponent("made")
            let exists = { FileManager.default.fileExists(atPath: made.path) }
            tasks.workspace = folder
            command("refused", ["touch", "made"])
            try await respond(.alertFirstButtonReturn)
            var answer = try await reply()
            guard answer["error"] as? String == "declined", !exists() else { throw Check.wrongResult }
            command("withheld", ["touch", "made"])
            try await respond(.alertSecondButtonReturn)
            // The only remaining sheet asks whether to share the result.
            try await Task.sleep(for: .seconds(1))
            guard replies.isEmpty, exists() else { throw Check.wrongResult }
            try await respond(.alertFirstButtonReturn)
            answer = try await reply()
            guard answer["error"] as? String == "result_withheld" else { throw Check.wrongResult }
            command("shared", ["ls"])
            try await respond(.alertSecondButtonReturn)
            try await Task.sleep(for: .seconds(1))
            try await respond(.alertSecondButtonReturn)
            answer = try await reply()
            guard (answer["output"] as? String)?.contains("made") == true else { throw Check.wrongResult }
            var running: String?
            tasks.commandChanged = { running = $0 }
            func waitForCommand() async throws -> String {
                for _ in 0..<160 where running == nil { try await Task.sleep(for: .milliseconds(25)) }
                guard let running, window.attachedSheet == nil, replies.isEmpty else { throw Check.wrongResult }
                return running
            }
            command("stopped", ["sleep", "15"])
            try await respond(.alertSecondButtonReturn)
            let stopped = try await waitForCommand()
            tasks.stopCommand(stopped)
            answer = try await reply()
            guard answer["error"] as? String == "cancelled", running == nil else { throw Check.wrongResult }
            command("cancelled", ["sleep", "15"])
            try await respond(.alertSecondButtonReturn)
            guard tasks.activeCommand == "cancelled" else { throw Check.wrongResult }
            tasks.cancel()
            answer = try await reply()
            guard answer["error"] as? String == "cancelled", tasks.activeCommand == nil else { throw Check.wrongResult }
            try await Task.sleep(for: .milliseconds(500))
            guard window.attachedSheet == nil, replies.isEmpty else { throw Check.wrongResult }

            let policy = tasks.policy
            precondition(policy.decision(.read) == .ask)
            policy.change { $0.device = .allow }
            precondition(policy.decision(.write) == .ask && policy.decision(.application) == .ask)
            precondition(policy.decision(.command) == .ask)
            try "hello".write(to: folder.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
            func request(_ id: String, _ action: String, _ arguments: [String]) {
                stage = id
                tasks.review(["id": id, "action": action, "arguments": arguments, "reason": "Example"]) {
                    replies.append($0)
                }
            }

            for id in ["read1", "read2"] {
                request(id, "project_read", ["note.txt"])
                answer = try await reply()
                guard (answer["output"] as? String)?.hasSuffix("hello") == true, window.attachedSheet == nil
                else { throw Check.wrongResult }
            }
            request("search", "project_search", [".", "hello"])
            answer = try await reply()
            guard (answer["output"] as? String)?.contains("note.txt") == true else { throw Check.wrongResult }
            request("ask-write", "project_write", ["created.txt", "a", "new"])
            try await respond(.alertFirstButtonReturn)
            answer = try await reply()
            guard answer["error"] as? String == "declined" else { throw Check.wrongResult }
            policy.change { $0.overrides[MacPolicy.Kind.write.rawValue] = .allow }
            request("authorized-write", "project_write", ["created.txt", "a", "new"])
            answer = try await reply()
            guard answer["ok"] as? Bool == true else { throw Check.wrongResult }
            request("duplicate-write", "project_write", ["created.txt", "b", "new"])
            answer = try await reply()
            guard answer["ok"] as? Bool == false,
                try String(contentsOf: folder.appendingPathComponent("created.txt"), encoding: .utf8) == "a"
            else { throw Check.wrongResult }
            let finder = ["status", "com.apple.finder"]
            request("remember-app", "mac_app", finder)
            try await respond(
                NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3))
            answer = try await reply()
            guard answer["ok"] as? Bool == true, policy.decision(.application, application: finder) == .allow,
                policy.decision(.application, application: ["open", finder[1]]) == .ask,
                policy.decision(.application, application: ["status", "com.apple.TextEdit"]) == .ask
            else { throw Check.wrongResult }
            request("app-status", "mac_app", ["status", "com.apple.finder"])
            answer = try await reply()
            guard answer["ok"] as? Bool == true else { throw Check.wrongResult }
            policy.change { $0.preview = true }
            request("preview-read", "project_read", ["note.txt"])
            try await respond(.alertFirstButtonReturn)
            answer = try await reply()
            guard answer["error"] as? String == "declined" else { throw Check.wrongResult }
            policy.change {
                $0.preview = false; $0.device = .ask
            }
            request("revoked-read", "project_read", ["note.txt"])
            try await respond(.alertFirstButtonReturn)
            answer = try await reply()
            guard answer["error"] as? String == "declined" else { throw Check.wrongResult }

            func popup(_ view: NSView) -> NSPopUpButton? {
                if let picker = view as? NSPopUpButton { return picker }
                for child in view.subviews { if let picker = popup(child) { return picker } }
                return nil
            }
            command("remember-ls", ["ls"])
            for _ in 0..<120 where window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(25)) }
            guard let sheet = window.attachedSheet?.contentView, let selector = popup(sheet) else {
                throw Check.missingSheet
            }
            selector.selectItem(at: 1)
            try await respond(.alertSecondButtonReturn)
            answer = try await reply()
            guard answer["ok"] as? Bool == true, policy.settings.exceptions.count == 1 else { throw Check.wrongResult }
            command("repeat-ls", ["ls"])
            answer = try await reply()
            guard (answer["output"] as? String)?.contains("note.txt") == true else { throw Check.wrongResult }
            command("new-args", ["ls", "-l"])
            try await respond(.alertFirstButtonReturn)
            answer = try await reply()
            guard answer["error"] as? String == "declined" else { throw Check.wrongResult }
            policy.change { $0.device = .deny }
            command("overridden-ls", ["ls"])
            answer = try await reply()
            guard answer["error"] as? String == "policy_denied" else { throw Check.wrongResult }
            policy.forget()
            precondition(policy.verifiedFolder == nil && policy.settings.exceptions.isEmpty)
            precondition(policy.settings.overrides[MacPolicy.Kind.write.rawValue] == nil)
            request("blocked-no-picker", "project_read", ["note.txt"])
            answer = try await reply()
            guard answer["error"] as? String == "policy_denied" else { throw Check.wrongResult }
            let suite = "MacPolicyChecks." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            MacPolicy(pair: "A", defaults: defaults).change { $0.device = .deny }
            precondition(MacPolicy(pair: "A", defaults: defaults).decision(.system) == .deny)
            precondition(MacPolicy(pair: "B", defaults: defaults).decision(.system) == .ask)
            let saved = MacPolicy(pair: "A", defaults: defaults)
            saved.useAccount(.allow)
            precondition(MacPolicy(pair: "A", defaults: defaults).userAccount)
            precondition(!MacPolicy(pair: "B", defaults: defaults).userAccount)
            let fill = ["set_text", "com.example.Editor", "ax_1234567890abcdef", "test value"]
            let windowRequest: [String: Any] = ["id": "test", "reason": "Edit", "action": "mac_window", "arguments": fill]
            precondition(MacTaskRequest(windowRequest) == nil)
            precondition(MacTaskRequest(windowRequest, userAccount: true)?.applicationArguments == fill)
            precondition(MacTaskRequest(windowRequest.merging(["arguments": ["press", fill[1], "stale"]]) { _, b in b }, userAccount: true) == nil)
            let draft = ["set_text", MacWindowActions.ownApp, "draft_39d68541-6eaa-4ac7-a000-5112816a1617", "أهلاً"]
            precondition(MacWindowActions.valid(draft))
            precondition(saved.decision(.window, application: draft) == .allow)
            precondition(!MacWindowPolicy.permits(draft)) // The generic AX helper never handles drafts.
            precondition(!MacWindowActions.valid(["set_text", fill[1], draft[2], draft[3]]))
            precondition(saved.decision(.window, application: ["set_text", draft[1], fill[2], draft[3]]) == .deny)
            let inspect = ["inspect", fill[1]]
            guard saved.decision(.window, application: inspect) == .allow,
                saved.decision(.window, application: fill) == .allow,
                saved.decision(.window, application: ["inspect", "dev.usualbot.local.UsualBot"]) == .allow,
                saved.decision(.window, application: ["press", "dev.usualbot.local.UsualBot", fill[2]]) == .deny,
                saved.decision(.window, application: ["inspect", "com.apple.SecurityAgent"]) == .deny
            else { throw Check.wrongResult }
            // A focused reading is the same operation, so it follows the same decision.
            let focused = inspect + ["Add to cart"]
            precondition(MacTaskRequest(windowRequest.merging(["arguments": focused]) { _, b in b }, userAccount: true)?.applicationArguments == focused)
            precondition(MacTaskRequest(windowRequest.merging(["arguments": inspect + [""]]) { _, b in b }, userAccount: true) == nil)
            precondition(saved.decision(.window, application: focused) == .allow)
            saved.change { $0.appRules["inspect " + fill[1]] = .deny }
            precondition(saved.decision(.window, application: focused) == .deny)
            saved.change { $0.appRules = [:] }
            saved.rememberApp(.allow, arguments: focused)
            precondition(saved.settings.appRules == ["inspect com.example.Editor": .allow])
            saved.change { $0.appRules = [:] }
            saved.change { $0.reviewChanges = true }
            precondition(saved.decision(.window, application: inspect) == .allow)
            precondition(saved.decision(.window, application: fill) == .ask)
            saved.change { $0.device = .ask }
            saved.rememberApp(.allow, arguments: fill)
            precondition(saved.settings.appRules == ["set_text com.example.Editor": .allow])
            precondition(saved.decision(.window, application: fill) == .allow)
            precondition(saved.decision(.window, application: ["inspect", fill[1]]) == .ask)
            precondition(saved.decision(.window, application: ["set_text", "com.example.Other"]) == .ask)
            saved.change { $0.overrides[MacPolicy.Kind.window.rawValue] = .deny }
            precondition(saved.decision(.window, application: fill) == .deny)
            saved.useProject()
            precondition(saved.decision(.window, application: fill) == .deny)
            precondition(!MacPolicy(pair: "A", defaults: defaults).userAccount && saved.decision(.read) == .deny)
            guard let external = ProcessInfo.processInfo.environment["IOLITE_CHECK_FOLDER"] else {
                throw Check.wrongResult
            }
            let path = external + "/Tokenizer.swift"
            policy.useAccount(.ask)
            request("ask-account", "project_write", [path, "will not run", "new"])
            try await respond(.alertFirstButtonReturn)
            answer = try await reply()
            guard answer["error"] as? String == "declined" else { throw Check.wrongResult }
            policy.change { $0.device = .allow }
            precondition(policy.verifiedFolder == nil && policy.decision(.command) == .allow)
            request("create-external", "project_write", [path, "hello", "new"])
            answer = try await reply()
            guard answer["ok"] as? Bool == true else { throw Check.wrongResult }
            request("read-external", "project_read", [path])
            answer = try await reply()
            guard (answer["output"] as? String)?.hasSuffix("hello") == true else { throw Check.wrongResult }
            tasks.review([
                "id": "run-external", "action": "run_command", "arguments": ["/bin/cat", "Tokenizer.swift"],
                "cwd": external, "reason": "Check account working folder", "timeout": 10,
            ]) { replies.append($0) }
            answer = try await reply()
            guard (answer["output"] as? String)?.contains("hello") == true else { throw Check.wrongResult }
            command("home-directory", ["pwd"])
            answer = try await reply()
            guard (answer["output"] as? String)?.contains(MacCommand.userHome.path) == true else {
                throw Check.wrongResult
            }
            command("revoke-running", ["sleep", "15"])
            let automatic = try await waitForCommand()
            tasks.stopCommand(stopped)
            guard running == automatic, replies.isEmpty, window.attachedSheet == nil else { throw Check.wrongResult }
            print("PASS nonmodal command, local stop and stale stop isolation")
            policy.useProject()
            answer = try await reply()
            guard answer["error"] as? String == "cancelled" else { throw Check.wrongResult }
            request("revoked-account", "project_read", [path])
            answer = try await reply()
            guard answer["error"] as? String == "policy_denied", policy.decision(.command) == .deny
            else { throw Check.wrongResult }
            print("PASS local Mac account authorization, external files, home, cwd, cancellation and scoped grants")
            print("PASS automatic project, app and command actions, consent, revocation and pairing isolation")
        }

        static func scratch() throws -> URL {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return URL(fileURLWithPath: MacCommand.realPath(folder.path)!, isDirectory: true)
        }

        static func accountRequests() {
            let item: [String: Any] = [
                "id": "cmd", "reason": "Check", "action": "run_command", "arguments": ["pwd"], "timeout": 10,
            ]
            func parse(_ changes: [String: Any], _ account: Bool = true) -> MacTaskRequest? {
                MacTaskRequest(item.merging(changes) { _, value in value }, userAccount: account)
            }
            precondition(parse(["userAccount": true], false) == nil)
            precondition(parse(["userAccount": true]) == nil)
            precondition(parse(["cwd": "/tmp"], false) == nil)
            precondition(parse(["cwd": "/tmp"])?.workingDirectory?.path == "/tmp")
            precondition(parse(["cwd": "/"])?.workingDirectory?.path == "/")
            precondition(parse(["cwd": "/tmp", "action": "machine_info"]) == nil)
            for cwd in ["../folder", "/a/..", "/a/./b", "~", "/a//b", "/a\nb", "/foo/", ""] {
                precondition(parse(["cwd": cwd]) == nil)
            }
            precondition(parse(["arguments": ["/bin/pwd"]], false) == nil)
            precondition(parse(["arguments": ["/bin/pwd"]]) != nil)
            precondition(parse(["arguments": ["sh", "-c", "pwd"]]) != nil)
            precondition(parse(["arguments": ["sh", "-c", "pwd"]], false) == nil)
            precondition(
                MacAccountFile(.projectRead, arguments: ["/Users/A/project/Tokenizer.swift"], home: "/Users/A") != nil)
            for path in ["/Users/A/.gitignore", "/Users/A/.github/workflows/test.yml", "/Users/A/Token.swift"] {
                precondition(MacAccountFile(.projectRead, arguments: [path], home: "/Users/A") != nil)
            }
            for path in [
                "/Users/A/.ssh/config", "/Users/A/.aws/config", "/Users/A/paired-mac.json", "/Users/A/secrets.json",
            ] {
                precondition(MacAccountFile(.projectRead, arguments: [path], home: "/Users/A") == nil)
            }
            precondition(MacAccountFile(.projectRead, arguments: ["/Users/A/.env"], home: "/Users/A") == nil)
            precondition(MacAccountFile(.projectRead, arguments: ["../x"], home: "/Users/A") == nil)
            precondition(MacAccountFile(.projectRead, arguments: ["x"], home: "/Users/A")?.directory == "/Users/A")
        }

        static func requests() {
            let now = Date()
            let request: [String: Any] = [
                "id": "c1", "action": "run_command", "arguments": ["git", "status", ""], "reason": "Check",
                "timeout": 60,
                "expiresAt": now.timeIntervalSince1970 + 5000,
            ]
            let parsed = MacTaskRequest(request, now: now)
            precondition(parsed?.command?.arguments == ["git", "status", ""] && parsed?.command?.timeout == 60)
            precondition(parsed?.expires == now.addingTimeInterval(600))
            precondition(parsed?.decideBy == now.addingTimeInterval(120))
            let changes: [[String: Any]] = [
                ["arguments": [String]()], ["arguments": ["/bin/ls"]], ["arguments": ["../ls"]],
                ["arguments": ["ls\n"]],
                ["arguments": ["git status"]], ["arguments": ["ls", "a\nb"]], ["arguments": ["ls", "a\u{202E}b"]],
                ["arguments": ["sudo", "ls"]], ["arguments": ["osascript", "x"]], ["arguments": ["sh"]],
                ["arguments": ["sh", "-c", "ls"]], ["arguments": ["zsh", "+x", "a"]],
                ["arguments": ["ls", 1] as [Any]],
                ["arguments": Array(repeating: "a", count: 65)],
                ["arguments": ["ls", String(repeating: "a", count: 4096)]],
                ["arguments": ["curl", "Authorization: x"]], ["timeout": 0], ["timeout": 301], ["timeout": true],
                ["timeout": 1.5], ["timeout": "60"], ["folder": "/tmp"], ["action": "machine_info"],
            ]
            for change in changes {
                precondition(
                    MacTaskRequest(request.merging(change, uniquingKeysWith: { _, next in next }), now: now) == nil,
                    "\(change)")
            }
            precondition(MacTaskRequest(request.filter { $0.key != "timeout" }) == nil)
            precondition(MacCommand(arguments: ["sh", "build.sh", "-c"], timeout: 1) != nil)
            precondition(
                MacCommand(arguments: ["ls", "a b", "", "\"\\"], timeout: 1)?.review(tool: "/bin/ls")
                    == #""/bin/ls"\#n"a b"\#n""\#n"\"\\""#)
            let home = String(cString: getpwuid(getuid()).pointee.pw_dir)
            for path in ["/", "/Users", home, home + "/Library", "/System", "/usr/bin", "/Applications", "/Volumes"] {
                precondition(MacCommand.workspace(URL(fileURLWithPath: path)) == nil, path)
            }
            precondition(MacCommand.workspace(URL(fileURLWithPath: "/Users/Shared"))?.path == "/Users/Shared")
        }

        static func project(_ action: String, _ arguments: [String]) -> MacProjectFiles? {
            MacTaskRequest(["id": "p1", "action": action, "arguments": arguments, "reason": "Check"])?.project
        }

        static func projectRequests() {
            let digest = String(repeating: "a1", count: 32)
            let good: [(String, [String])] = [
                ("project_list", ["."]), ("project_list", ["src/lib"]), ("project_read", ["ملف.txt"]),
                ("project_search", [".", "a.*b"]), ("project_write", ["a b.txt", "", "new"]),
                ("project_write", ["a.txt", String(repeating: "x", count: 16 * 1024), digest]),
            ]
            for (action, arguments) in good {
                let parsed = project(action, arguments)
                precondition(parsed != nil && parsed?.writes == (action == "project_write"), action)
            }
            let paths = [
                "", ".", "/etc/hosts", "..", "../a", "a/../b", "a/./b", "a//b", "a/", "./a", ".env", "a/.git/config",
                "id_rsa", "keys/server.pem", "a\nb", "a\u{0}b", "a\u{202E}b", String(repeating: "a", count: 256),
                Array(repeating: "a", count: 17).joined(separator: "/"),
            ]
            for path in paths {
                precondition(project("project_read", [path]) == nil, path)
                precondition(project("project_write", [path, "x", "new"]) == nil, path)
                guard path != "." else { continue }
                precondition(project("project_list", [path]) == nil, path)
                precondition(project("project_search", [path, "x"]) == nil, path)
            }
            let bad: [(String, [String])] = [
                ("project_list", []), ("project_read", ["a", "b"]), ("project_search", ["."]),
                ("project_search", [".", ""]), ("project_search", [".", "  "]), ("project_search", [".", "a\nb"]),
                ("project_search", [".", "password="]), ("project_search", [".", String(repeating: "a", count: 257)]),
                ("project_write", ["a", "b"]), ("project_write", ["a", "b", ""]), ("project_write", ["a", "b", "NEW"]),
                ("project_write", ["a", "b", digest.uppercased()]), ("project_write", ["a", "b", digest + "a"]),
                ("project_write", ["a", "b\u{0}", "new"]), ("project_write", ["a", "API_KEY=example", "new"]),
                ("project_write", ["a", String(repeating: "x", count: 16 * 1024 + 1), "new"]),
            ]
            for (action, arguments) in bad { precondition(project(action, arguments) == nil, "\(action) \(arguments)") }
            let timed: [String: Any] = [
                "id": "p1", "action": "project_list", "arguments": ["."], "reason": "Check", "timeout": 5,
            ]
            precondition(MacTaskRequest(timed) == nil)
            let text = "one\n\ttwo  \n"
            let review = project("project_write", ["src/a.txt", text, digest])!.review
            precondition(review.contains("src/a.txt") && review.contains(digest) && review.hasSuffix("\n\n" + text))
            precondition(project("project_search", ["src", "needle"])!.review.contains("needle"))
        }

        static func applicationRequests() {
            let request: [String: Any] = [
                "id": "a1", "action": "mac_app", "arguments": ["open", "com.example.App"], "reason": "Check",
            ]
            let parsed = MacTaskRequest(request)
            precondition(parsed?.applicationArguments == ["open", "com.example.App"])
            var named = MacTaskRequest(request.merging(["arguments": ["open", "name:Sample App"]]) { _, b in b })!
            precondition(!named.resolveApplication("../App"))
            precondition(named.resolveApplication("com.example.Test"))
            precondition(named.applicationArguments == ["open", "com.example.Test"])
            precondition(!named.resolveApplication("com.example.Other"))
            precondition(parsed?.project == nil && parsed?.command == nil)
            let changes: [[String: Any]] = [
                ["arguments": [String]()], ["arguments": ["quit", "com.example.App"]], ["arguments": ["open", "/App"]],
                ["timeout": 5], ["action": "machine_info"],
            ]
            for change in changes {
                precondition(
                    MacTaskRequest(request.merging(change, uniquingKeysWith: { _, next in next })) == nil, "\(change)")
            }
            let other = MacTaskRequest(["id": "a1", "action": "project_list", "arguments": ["."], "reason": "Check"])
            precondition(other?.project != nil && other?.applicationArguments == nil)
        }

        static func projectFiles() throws {
            let fm = FileManager.default
            let folder = try scratch(), outside = try scratch()
            defer { for url in [folder, outside] { try? fm.removeItem(at: url) } }
            func put(_ path: String, _ text: String, in base: URL? = nil) throws {
                let url = (base ?? folder).appendingPathComponent(path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url)
            }
            func disk(_ path: String) throws -> String {
                String(decoding: try Data(contentsOf: folder.appendingPathComponent(path)), as: UTF8.self)
            }
            func run(_ action: String, _ arguments: String..., edit: () throws -> Void = {}) throws -> String {
                try project("project_" + action, arguments)!.run(in: folder, beforeCommit: edit)
            }
            func fails(
                _ failure: MacTaskAction.Failure, line: UInt = #line, _ body: @autoclosure () throws -> String
            ) {
                do {
                    let output = try body()
                    preconditionFailure("Expected \(failure), got \(output)", line: line)
                } catch {
                    precondition(error as? MacTaskAction.Failure == failure, "\(error)", line: line)
                }
            }
            /// Unlike `precondition`, takes a value that had to be read with `try`.
            func expect(_ passed: Bool, line: UInt = #line) { precondition(passed, line: line) }
            func sha(_ output: String) -> String {
                let line = output.split(separator: "\n").first { $0.hasPrefix("sha256: ") }!
                return String(line.dropFirst(8))
            }
            func drafts() throws -> [String] {
                try fm.contentsOfDirectory(atPath: folder.appendingPathComponent("src").path)
                    .filter { $0.hasPrefix(".") }
            }

            // Find, read, change and read again, as a Bot would.
            let source = "func greet() {\r\n\tprint(\"أهلا\")\n}"
            try put("src/greet.swift", source)
            let script = folder.appendingPathComponent("src/greet.swift").path
            precondition(chmod(script, 0o750) == 0)
            try expect(run("list", ".") == "src/")
            try expect(run("list", "src") == "greet.swift\t\(source.utf8.count) bytes")
            try expect(run("search", ".", "greet()") == "src/greet.swift:1: func greet() {")
            try expect(run("search", "src/greet.swift", "أهلا") == "src/greet.swift:2: \tprint(\"أهلا\")")
            try expect(run("search", ".", "gre.t") == "No matches.")
            let first = try run("read", "src/greet.swift")
            precondition(first.hasSuffix("\n\n" + source) && first.contains("bytes: \(source.utf8.count)\n"))
            let next = source + "\ngreet()\n"
            let saved = try run("write", "src/greet.swift", next, sha(first))
            try expect(disk("src/greet.swift") == next)
            try expect(sha(run("read", "src/greet.swift")) == sha(saved))
            var info = stat()
            precondition(stat(script, &info) == 0 && info.st_mode & 0o777 == 0o750)
            try expect(run("write", "src/empty.txt", "", "new").hasPrefix("Created src/empty.txt\n"))
            // The well-known digest of no bytes.
            try expect(
                sha(run("read", "src/empty.txt"))
                    == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")

            // Nothing is replaced without the digest of what is there now, even at the last moment.
            fails(.exists, try run("write", "src/greet.swift", "x", "new"))
            fails(.changed, try run("write", "src/greet.swift", "x", sha(first)))
            fails(.missing, try run("write", "src/none.txt", "x", sha(first)))
            fails(.missing, try run("write", "none/a.txt", "x", "new"))
            fails(
                .changed,
                try run("write", "src/greet.swift", "x", sha(saved), edit: { try put("src/greet.swift", "edited") }))
            try expect(disk("src/greet.swift") == "edited")
            fails(.exists, try run("write", "src/late.txt", "x", "new", edit: { try put("src/late.txt", "theirs") }))
            try expect(disk("src/late.txt") == "theirs")
            let late = try sha(run("read", "src/late.txt"))
            fails(
                .changed,
                try run(
                    "write", "src/late.txt", "x", late,
                    edit: { try fm.removeItem(at: folder.appendingPathComponent("src/late.txt")) }))
            precondition(!fm.fileExists(atPath: folder.appendingPathComponent("src/late.txt").path))
            try put("src/fixed.txt", "fixed")
            let fixed = try sha(run("read", "src/fixed.txt"))
            precondition(chmod(folder.appendingPathComponent("src/fixed.txt").path, 0o444) == 0)
            precondition((try? run("write", "src/fixed.txt", "x", fixed)) == nil)
            try expect(disk("src/fixed.txt") == "fixed")
            try expect(drafts().isEmpty)

            // Links, special files and private names lead nowhere, and searches don't mention them.
            try put("target.txt", "needle outside", in: outside)
            let target = outside.appendingPathComponent("target.txt")
            try put("trap/plain.txt", "needle inside")
            try put("trap/.hidden", "needle")
            try put("trap/server.pem", "needle")
            try put("trap/node_modules/a.js", "needle")
            try put("trap/config.txt", "needle password=example\nneedle shown")
            try put("trap/keyfile.txt", "-----BEGIN PRIVATE KEY-----\nneedle\n-----END PRIVATE KEY-----")
            try Data([0, 1, 255] + Data("needle".utf8)).write(to: folder.appendingPathComponent("trap/binary"))
            let trap = folder.appendingPathComponent("trap")
            try fm.createSymbolicLink(at: trap.appendingPathComponent("link.txt"), withDestinationURL: target)
            try fm.createSymbolicLink(at: trap.appendingPathComponent("away"), withDestinationURL: outside)
            try fm.linkItem(at: target, to: trap.appendingPathComponent("hard.txt"))
            precondition(mkfifo(trap.appendingPathComponent("pipe").path, 0o600) == 0)
            for path in ["link.txt", "away/target.txt", "hard.txt", "pipe", "node_modules", "PLAIN.TXT"] {
                precondition((try? run("read", "trap/" + path)) == nil, path)
                precondition((try? run("write", "trap/" + path, "x", late)) == nil, path)
                precondition((try? run("write", "trap/" + path, "x", "new")) == nil, path)
            }
            precondition((try? run("list", "trap/away")) == nil && (try? run("search", "trap/away", "needle")) == nil)
            fails(.privateData, try run("read", "trap/config.txt"))
            fails(.notText, try run("read", "trap/binary"))
            try expect(String(contentsOf: target, encoding: .utf8) == "needle outside")
            let listed = try run("list", "trap")
            for name in ["link", "away", "hard", "pipe", "hidden", "pem"] {
                precondition(!listed.contains(name + ".") && !listed.contains(name + "/"), listed)
            }
            precondition(listed.contains("plain.txt\t") && listed.contains("node_modules/"))
            let found = try run("search", ".", "needle").split(separator: "\n")
            precondition(
                found.dropLast() == ["trap/config.txt:2: needle shown", "trap/plain.txt:1: needle inside"], "\(found)")
            try expect(run("search", "trap/node_modules", "needle") == "trap/node_modules/a.js:1: needle")
            // A linked project folder isn't the folder that was approved.
            let alias = outside.appendingPathComponent("alias")
            try fm.createSymbolicLink(at: alias, withDestinationURL: folder)
            precondition((try? project("project_list", ["."])!.run(in: alias)) == nil)

            // Every result fits, and says when something is missing.
            try put("big/edge.txt", String(repeating: "a", count: MacProjectFiles.readLimit))
            try expect(run("read", "big/edge.txt").utf8.count <= MacTaskAction.byteLimit)
            try put("big/over.txt", String(repeating: "a", count: MacProjectFiles.readLimit + 1))
            fails(.tooLarge, try run("read", "big/over.txt"))
            try put("big/lines.txt", String(repeating: String(repeating: "ب", count: 170) + "hit\n", count: 300))
            try put("big/wide.txt", String(repeating: "ب", count: 5001) + "wide" + String(repeating: "ب", count: 5001))
            let hits = try run("search", ".", "hit")
            precondition(hits.utf8.count <= MacTaskAction.byteLimit && hits.contains("Partial result"))
            let wide = try run("search", ".", "wide")
            precondition(wide.utf8.count < 500 && wide.contains("wideب") && !wide.contains("\u{FFFD}"))
            for index in 0..<300 { try put("many/\(index)-" + String(repeating: "n", count: 150), "") }
            let many = try run("list", "many")
            precondition(many.utf8.count <= MacTaskAction.byteLimit && many.contains("Partial result"))
        }

        static func reports() {
            func report(_ head: String, _ tail: String = "", total: Int? = nil) -> String {
                let head = Data(head.utf8), tail = Data(tail.utf8)
                return MacCommandResult(
                    head: head, tail: tail, total: total ?? head.count + tail.count, status: 0, ending: .exited,
                    seconds: 1
                ).report
            }
            precondition(report("").hasSuffix("No output."))
            let plain = report("\u{1B}[31mred\u{1B}[0m\r\nok\u{0}\u{200F}\n")
            precondition(plain.hasSuffix("red\nok\n") && !plain.unicodeScalars.contains { $0 == "\u{1B}" })
            let hidden = report(
                "before\nAPI_KEY=example-value\npostgres://user:example@host/db\n-----BEGIN RSA PRIVATE KEY-----\n"
                    + "abcdef\n-----END RSA PRIVATE KEY-----\nafter")
            precondition(hidden.contains("before\n") && hidden.hasSuffix("after"))
            for secret in ["example", "abcdef", "PRIVATE KEY"] { precondition(!hidden.contains(secret), secret) }
            // A split line is dropped on both sides, and a key without its beginning is hidden.
            let split = report("one\nPASSWO", "example\nkeybody\n-----END PRIVATE KEY-----\ntwo", total: 90_000)
            precondition(split.contains("one") && split.hasSuffix("two") && split.contains("left out"))
            for secret in ["PASSWO", "example", "keybody"] { precondition(!split.contains(secret), secret) }
            let noise = MacCommandResult(
                head: Data(repeating: 0xff, count: MacCommandResult.headLimit),
                tail: Data(repeating: 0xff, count: MacCommandResult.tailLimit),
                total: MacCommandResult.headLimit + MacCommandResult.tailLimit, status: 0, ending: .exited, seconds: 1)
            precondition(noise.report.utf8.count <= MacTaskAction.byteLimit)
        }

        /// Real processes, in the real helper, in a folder this app hands over.
        static func commands() async throws {
            let folder = try scratch()
            defer { try? FileManager.default.removeItem(at: folder) }
            let secret = try scratch().appendingPathComponent("app-only")
            defer { try? FileManager.default.removeItem(at: secret.deletingLastPathComponent()) }
            try Data("app data".utf8).write(to: secret)
            func run(_ arguments: [String], timeout: Int = 20) async throws -> MacCommandResult {
                let command = MacCommand(arguments: arguments, timeout: timeout)!
                let session = MacCommandSession()
                defer { session.close() }
                return try await session.run(command, tool: try await session.resolve(command), in: folder)
            }
            func script(_ text: String, timeout: Int = 20) async throws -> MacCommandResult {
                try Data(text.utf8).write(to: folder.appendingPathComponent("check.sh"))
                return try await run(["sh", "check.sh"], timeout: timeout)
            }
            func text(_ result: MacCommandResult) -> String { String(decoding: result.head, as: UTF8.self) }

            let literal = try await run(["echo", "$HOME", "*", "; ls", "a b"])
            precondition(text(literal) == "$HOME * ; ls a b\n" && literal.status == 0)
            let place = try await run(["pwd"])
            precondition(text(place) == folder.path + "\n")
            let failed = try await script("echo out; echo err >&2; echo made > file; exit 3")
            precondition(failed.status == 3 && text(failed) == "out\nerr\n")
            precondition(FileManager.default.fileExists(atPath: folder.appendingPathComponent("file").path))
            let git = try await run(["git", "init", "-q", "repo"])
            precondition(git.status == 0, text(git))
            try Data("int main(void) { return 0; }".utf8).write(to: folder.appendingPathComponent("a.c"))
            let compiled = try await run(["clang", "a.c", "-o", "a.out"])
            precondition(compiled.status == 0, text(compiled))

            let tests = #"{"scripts":{"test":"node --test"}}"#
            try Data(tests.utf8).write(to: folder.appendingPathComponent("package.json"))
            try Data("require('node:test')('adds', () => {})".utf8)
                .write(to: folder.appendingPathComponent("add.test.js"))
            for tool in [["npm", "test"], ["python3", "-c", "import json, ssl, sqlite3"]] {
                let session = MacCommandSession()
                let found = (try? await session.resolve(MacCommand(arguments: tool, timeout: 1)!)) != nil
                session.close()
                guard found else {
                    print("SKIP", tool[0], "isn't installed")
                    continue
                }
                let ran = try await run(tool, timeout: 60)
                precondition(ran.status == 0, ran.report)
            }

            let home = String(cString: getpwuid(getuid()).pointee.pw_dir)
            for path in [secret.deletingLastPathComponent().path, home + "/Desktop", home + "/.ssh"] {
                let denied = try await run(["ls", path])
                precondition(denied.status != 0, "The helper reached \(path)")
            }
            let unread = try await run(["cat", secret.path])
            precondition(unread.status != 0 && !text(unread).contains("app data"))
            let network = try await run(["nc", "-z", "-w", "2", "127.0.0.1", "9120"])
            precondition(network.status != 0)
            let environment = text(try await run(["env"]))
            precondition(environment.contains("/dev.usualbot.local.taskchecks.commands/"))
            for name in ["USER=", "SSH_AUTH_SOCK=", "XPC_"] { precondition(!environment.contains(name), environment) }

            let long = try await script("i=0; while [ $i -lt 20000 ]; do echo line $i; i=$((i+1)); done")
            precondition(long.head.count == MacCommandResult.headLimit && long.tail.count == MacCommandResult.tailLimit)
            precondition(long.report.contains("line 0\n") && long.report.hasSuffix("line 19999\n"))
            precondition(long.report.utf8.count <= MacTaskAction.byteLimit)

            // The limit ends children too, including one that ignores the first signal.
            let slow = try await script("sh -c 'trap \"\" TERM; sleep 4; sleep 4; echo late > late' & wait", timeout: 1)
            precondition(slow.ending == .timedOut && slow.seconds < 5)
            // A background child can't hold a finished command open.
            let quick = try await script("sleep 9 & echo done")
            precondition(quick.ending == .exited && quick.seconds < 5 && text(quick) == "done\n")
            try await Task.sleep(for: .seconds(8))
            precondition(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("late").path))

            let missing = MacCommandSession()
            let none = try? await missing.resolve(MacCommand(arguments: ["no-such-tool"], timeout: 1)!)
            precondition(none == nil)
            missing.close()
        }

        /// The script around this check kills the app here and expects the command to end with it.
        static func abandon(_ marker: String) async throws {
            let session = MacCommandSession()
            let command = MacCommand(arguments: ["sleep", marker], timeout: 60)!
            _ = try await session.run(command, tool: try await session.resolve(command), in: try scratch())
        }

        static func fixtures() throws {
            let fm = FileManager.default
            let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: folder) }
            let file = folder.appendingPathComponent("Readme.md")
            let text = "اختبار\nTest\n"
            try Data(text.utf8).write(to: file)
            let read = try MacTaskAction.readFile.run(chosen: file)
            precondition(read == text)
            let info = try MacTaskAction.fileInfo.run(chosen: file)
            precondition(info.contains("\(text.utf8.count) bytes") && !info.contains(text) && !info.contains(file.path))
            let hidden = folder.appendingPathComponent(".env")
            try Data("other".utf8).write(to: hidden)
            let link = folder.appendingPathComponent("link")
            try fm.createSymbolicLink(at: link, withDestinationURL: file)
            for bad in [hidden, link, folder] { precondition((try? MacTaskAction.readFile.run(chosen: bad)) == nil) }
            let names = try MacTaskAction.listFolder.run(chosen: folder)
            precondition(names == "Readme.md")
            let summary = try MacTaskAction.folderSummary.run(chosen: folder)
            precondition(summary.contains("Files: 1") && !summary.contains("Readme"))
            for value in [
                "\u{0}", "api_key=example", "DB_PASSWORD=example", "AWS_ACCESS_KEY_ID=test",
                "Authorization: bearer demo", "-----BEGIN PRIVATE KEY-----", "   ",
            ] {
                precondition((try? MacTaskAction.plainText(Data(value.utf8))) == nil)
            }
            try Data(repeating: 65, count: MacTaskAction.byteLimit + 1).write(to: file)
            precondition((try? MacTaskAction.readFile.run(chosen: file)) == nil)
        }
    }
#endif
