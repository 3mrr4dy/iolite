#if MAC_APPLICATION_CHECKS
    import AppKit

    /// A standalone, sandboxed target. It opens only the fixture apps that the script builds.
    @main
    enum MacApplicationsChecks {
        nonisolated(unsafe) static var folder = ""

        @MainActor static func main() {
            folder = CommandLine.arguments[1]
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
                print("FAILED the checks did not finish in one minute")
                exit(1)
            }
            Task { @MainActor in
                do {
                    if CommandLine.arguments.last == "--running" {
                        try await existing(CommandLine.arguments[3])
                    } else {
                        try await checks(CommandLine.arguments[2], outside: CommandLine.arguments[3])
                    }
                    exit(0)
                } catch {
                    print("FAILED", error)
                    exit(1)
                }
            }
            app.run()
        }

        @MainActor static func checks(_ fixture: String, outside: String) async throws {
            precondition(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil, "not sandboxed")
            for operation in ["status", "open", "activate"] {
                precondition(MacApplications.valid([operation, "com.apple.TextEdit"]))
            }
            let longest = "a." + String(repeating: "b", count: 153)
            precondition(MacApplications.valid(["status", longest]))
            let refused: [[String]] = [
                [], ["open"], ["quit", fixture], ["OPEN", fixture], ["open", fixture, "--flag"],
                ["open", ""], ["open", "TextEdit"], ["open", "/Applications/TextEdit.app"], ["open", "com.apple."],
                ["open", ".com.apple"], ["open", "com..apple"], ["open", "-a.TextEdit"],
                ["open", "com.apple.TextEdit\n"],
                ["open", "com.apple.Text Edit"], ["open", "https://example.com"], ["open", "com.apple.*"],
                ["open", "com.аpple.TextEdit"], ["open", longest + "b"],
            ]
            for arguments in refused {
                precondition(!MacApplications.valid(arguments), "accepted \(arguments)")
                await expect(.invalid, arguments)
            }
            print("PASS request validation")

            let missing = fixture + ".missing"
            await expect(.notFound, ["open", missing])
            await expect(.notRunning, ["activate", missing])
            try await expect("\(missing) isn’t in an Applications folder.", ["status", missing])
            precondition(NSWorkspace.shared.urlForApplication(withBundleIdentifier: outside) != nil, "not registered")
            await expect(.notFound, ["open", outside])
            print("PASS missing apps and apps outside the allowed folder")

            try await expect("\(fixture) isn’t running.", ["status", fixture])
            await expect(.notRunning, ["activate", fixture])
            let cancelled = Task { @MainActor in
                withUnsafeCurrentTask { $0?.cancel() }
                return try await MacApplications.run(["open", fixture])
            }
            if case .success = await cancelled.result { preconditionFailure("a cancelled request opened the app") }
            precondition(instances(fixture).isEmpty)

            try await expect("Opened \(fixture).", ["open", fixture])
            precondition(instances(fixture).count == 1)
            let status = try await MacApplications.run(["status", fixture])
            precondition(status.hasPrefix("\(fixture) is running"), status)
            precondition(MacApplications.resolve("Fixture") == fixture)
            precondition(MacApplications.resolve("../Fixture") == nil)
            precondition(MacApplications.resolve("Fixture\n") == nil)
            let both: Set = [fixture, outside]
            precondition(MacApplications.select(both, running: [fixture], installedMatches: [fixture]) == fixture)
            precondition(MacApplications.select(both, running: both, installedMatches: both) == nil)
            precondition(MacApplications.select(both, running: [], installedMatches: []) == nil)
            precondition(MacApplications.select(both, running: [outside], installedMatches: []) == nil)
            print("PASS open, exact name, duplicate installations and status")

            let previous = NSWorkspace.shared.frontmostApplication?.processIdentifier
            for operation in ["activate", "open"] {
                let report = try await MacApplications.run([operation, fixture], background: true)
                precondition(report.contains("background") && NSWorkspace.shared.frontmostApplication?.processIdentifier == previous)
            }
            print("PASS background open and activate keep the front app")
            for operation in ["activate", "open"] {
                do {
                    let result = try await MacApplications.run([operation, fixture])
                    precondition(result == "\(fixture) is in front." && instances(fixture).first?.isActive == true)
                    print("PASS \(operation) in front")
                } catch MacApplications.Failure.notFrontmost {
                    precondition(instances(fixture).first?.isActive == false)
                    print("PASS \(operation) reported a failed focus change")
                }
            }
            precondition(instances(fixture).count == 1, "a second copy opened")
        }

        @MainActor static func existing(_ identifier: String) async throws {
            for _ in 0..<60 {
                if let target = instances(identifier).first, target.isFinishedLaunching, target.activationPolicy == .regular {
                    precondition(!target.isActive, "fixture must start behind another application")
                    try await expect("\(identifier) is in front.", ["activate", identifier])
                    precondition(target.isActive && !target.isTerminated && instances(identifier) == [target])
                    print("PASS foreground reuses the same running application outside Applications")
                    return
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            failMissingFixture()
        }

        static func failMissingFixture() -> Never {
            print("FAILED the second fixture did not start")
            exit(1)
        }

        @MainActor static func instances(_ identifier: String) -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        }

        @MainActor static func expect(_ text: String, _ arguments: [String]) async throws {
            let result = try await MacApplications.run(arguments)
            precondition(result == text, result)
        }

        @MainActor static func expect(_ failure: MacApplications.Failure, _ arguments: [String]) async {
            do {
                let result = try await MacApplications.run(arguments)
                preconditionFailure("\(arguments) returned \(result)")
            } catch {
                precondition(error as? MacApplications.Failure == failure, "\(arguments) threw \(error)")
            }
        }
    }
#endif
