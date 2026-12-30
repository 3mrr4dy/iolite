#if MAC_TASK_CHECKS
    import AppKit

    /// A standalone, sandboxed target with no gateway, UI bridge or real conversation.
    @main
    enum MacTaskChecks {
        @MainActor static func main() throws {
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
            try fixtures()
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
                let app = NSApplication.shared
                app.setActivationPolicy(.prohibited)
                Task { @MainActor in
                    do {
                        try await sheets()
                        print("PASS native sheet approvals, declines and invalidation")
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
                print("No sheet for", stage, "visible", window.isVisible,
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
