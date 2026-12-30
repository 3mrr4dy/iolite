import Foundation

/// A sandboxed target with no gateway or UI. The script around it passes two scratch folders
/// that this process can't open, so whatever happens there was done by the helper.
@main
enum MacUserCommandChecks {
    static func main() async {
        setvbuf(stdout, nil, _IONBF, 0)
        let arguments = CommandLine.arguments
        do {
            switch arguments.count > 1 ? arguments[1] : "" {
            case "--validate": validation()
            case "--stranger": try await stranger()
            case "--abandon": _ = try await run(["sleep", arguments[2]], in: "/", timeout: 60)
            case "--run": try await checks(arguments[2], arguments[3])
            default: exit(2)
            }
        } catch {
            print("FAILED", error)
            exit(1)
        }
    }

    static func command(_ arguments: [String], timeout: Int = 20) -> MacCommand? {
        MacCommand(arguments: arguments, timeout: timeout, userAccount: true)
    }

    static func run(_ arguments: [String], in folder: String, timeout: Int = 20) async throws -> MacCommandResult {
        let session = MacCommandSession(userAccount: true)
        defer { session.close() }
        let command = command(arguments, timeout: timeout)!
        let tool = try await session.resolve(command)
        return try await session.run(command, tool: tool, in: URL(fileURLWithPath: folder, isDirectory: true))
    }

    static func text(_ result: MacCommandResult) -> String { String(decoding: result.head, as: UTF8.self) }

    static func expect(_ passed: Bool, _ what: String, _ detail: String = "") {
        guard !passed else { return }
        print("FAILED", what, detail)
        exit(1)
    }

    static func validation() {
        for allowed in [
            ["zsh", "-c", "a | b\n\tc"], ["zsh", "-lc", "x"], ["/bin/ls"], ["/tmp/a b/tool"], ["open", "-h"],
        ] {
            expect(command(allowed) != nil, "account command allowed", "\(allowed)")
        }
        for refused in [
            [], ["sudo", "ls"], ["/usr/bin/sudo", "ls"], ["/USR/BIN/SUDO"], ["su"], ["./tool"], ["~/tool"], ["a/b"],
            ["/bin/../bin/ls"], ["/bin/"], ["ls\n"], ["echo", "\u{202E}"], ["echo", "\r"], ["echo", "\0"],
            ["echo", String(repeating: "a", count: 16 * 1024)],
        ] {
            expect(command(refused) == nil, "account command refused", "\(refused)")
        }
        for timeout in [0, 301] { expect(command(["ls"], timeout: timeout) == nil, "time limit") }
        for refused in [["zsh", "-c", "x"], ["/bin/ls"], ["open", "x"], ["echo", "a\nb"]] {
            expect(MacCommand(arguments: refused, timeout: 1) == nil, "project rules are unchanged", "\(refused)")
        }
        expect(
            command(["sh", "-c", "a\n\\n"])?.review(tool: "/bin/sh") == "\"/bin/sh\"\n\"-c\"\n\"a\\n\\\\n\"", "review")
        print("PASS account command rules, with project rules unchanged")
    }

    /// Runs from a second program in the same app, signed with the same identifier.
    static func stranger() async throws {
        let project = MacCommandSession()
        let found = try await project.resolve(MacCommand(arguments: ["ls"], timeout: 1)!)
        project.close()
        expect(found.hasSuffix("/ls"), "the other program can look up services in this app")
        let account = MacCommandSession(userAccount: true)
        defer { account.close() }
        expect((try? await account.resolve(command(["ls"])!)) == nil, "another program is refused")
        print("PASS the account helper refuses a program that isn't the app")
    }

    static func checks(_ first: String, _ second: String) async throws {
        let home = MacCommand.userHome.path
        expect(home != NSHomeDirectory(), "the app is sandboxed, and userHome is the real home")
        expect(access(first, R_OK) != 0 && access(second, R_OK) != 0, "the app itself can't open the folders")

        let place = try await run(["zsh", "-c", "pwd; print -r -- $HOME; id -un; id -u"], in: first)
        expect(text(place) == "\(first)\n\(home)\n\(NSUserName())\n\(getuid())\n", "folder, home and user", text(place))
        let copied = try await run(["zsh", "-c", "cat input | tr a-z A-Z > '\(second)/output'; exit 3"], in: first)
        expect(copied.status == 3, "exit status", copied.report)
        let read = try await run(["/bin/cat", second + "/output"], in: "/")
        expect(text(read) == "FROM FIRST\n", "a file written across folders", read.report)
        // macOS won't run this from the project helper.
        let own = try await run([first + "/tool"], in: second)
        expect(text(own) == "own tool \(second)\n", "a program at a chosen path", own.report)
        print("PASS runs as this user, in and across chosen folders")

        let session = MacCommandSession(userAccount: true)
        for tool in ["no-such-tool", first + "/privileged"] {
            expect((try? await session.resolve(command([tool])!)) == nil, "not resolved", tool)
        }
        session.close()
        let project = MacCommandSession()
        let elsewhere = URL(fileURLWithPath: first)
        expect((try? await project.run(command(["ls"])!, tool: "/bin/ls", in: elsewhere)) == nil, "modes don't mix")
        expect((try? await project.file(action: "project_list", arguments: ["."], directory: first)) == nil, "no files")
        project.close()

        let loopback = """
            import socket
            server = socket.create_server(("127.0.0.1", 0))
            client = socket.create_connection(server.getsockname())
            peer = server.accept()[0]
            client.sendall(b"loopback"); print(peer.recv(8).decode())
            """
        let network = try await run(["python3", "-c", loopback], in: first)
        expect(text(network) == "loopback\n", "loopback network", network.report)
        let resolved = try await run(["ssh", "-F", first + "/ssh_config", "-G", "scratch-host"], in: first)
        expect(
            resolved.status == 0 && text(resolved).contains("hostname 127.0.0.1\n")
                && text(resolved).contains("port 1\n"), "ssh configuration", resolved.report)
        // Nothing listens on port 1, so this proves Git starts SSH and SSH opens a socket, and no more.
        let git = try await run(
            [
                "zsh", "-c",
                "GIT_CONFIG_GLOBAL=/dev/null GIT_SSH_COMMAND='ssh -F \(first)/ssh_config' git ls-remote scratch-host:x",
            ], in: first)
        expect(git.status != 0 && text(git).contains("127.0.0.1 port 1: Connection refused"), "Git SSH", git.report)
        let agent = try await run(["zsh", "-c", "[[ -S $SSH_AUTH_SOCK ]] && echo socket"], in: first)
        print(text(agent) == "socket\n" ? "PASS SSH agent socket" : "SKIP this login session has no SSH agent socket")
        print("PASS loopback network, SSH configuration and Git over SSH")

        let secret = try await run(["printf", "a\\npassword=%s\\nb\\n", "example"], in: first)
        expect(secret.report.contains("a\n[A line") && !secret.report.contains("example"), "redaction", secret.report)
        let environment = text(try await run(["env"], in: first))
        for name in ["XPC_", "USUAL"] { expect(!environment.contains(name), "clean environment", name) }

        let slow = try await run(
            ["zsh", "-c", "sh -c 'trap \"\" TERM; sleep 4; sleep 4; touch late' & wait"],
            in: first, timeout: 1)
        expect(slow.ending == .timedOut && slow.seconds < 5, "time limit", slow.report)
        let stopping = MacCommandSession(userAccount: true)
        Task {
            try? await Task.sleep(for: .seconds(1))
            stopping.stop()
        }
        let stopped = try await stopping.run(
            command(["sleep", "30"])!, tool: "/bin/sleep", in: URL(fileURLWithPath: first))
        expect(stopped.ending == .stopped && stopped.seconds < 5, "stop", stopped.report)
        let again = try? await stopping.run(command(["ls"])!, tool: "/bin/ls", in: URL(fileURLWithPath: first))
        expect(again == nil, "a session runs one command")
        stopping.close()

        // The script checks that neither file exists once both commands could have finished.
        let cancelled = Task { try await run(["zsh", "-c", "touch started; sleep 4; touch cancelled"], in: first) }
        try await Task.sleep(for: .seconds(2))
        cancelled.cancel()
        expect((try? await cancelled.value) == nil, "cancelled")
        print("PASS time limit, stop, cancellation and redaction")

        func file(_ action: String, _ arguments: [String]) async throws -> String {
            let session = MacCommandSession(userAccount: true)
            defer { session.close() }
            return try await session.file(action: action, arguments: arguments, directory: first)
        }
        let listed = try await file("project_list", ["."])
        expect(listed.contains("input"), "file list", listed)
        let image = try await file("mac_share_image", ["Screenshot Test PM.png"])
        expect(image == "iVBORw0KGgo=", "image bytes and screenshot name")
        for invalid in ["text.png", "link.png", "input"] {
            do {
                _ = try await file("mac_share_image", [invalid])
                expect(false, "unreadable image")
            } catch MacCommandSession.Failure.file {}
        }
        let contents = try await file("project_read", ["input"])
        expect(contents.contains("from first"), "file read", contents)
        do {
            _ = try await file("project_read", ["absent"])
            expect(false, "a missing file fails")
        } catch MacCommandSession.Failure.file(let reason) {
            expect(reason.contains("isn’t in the project"), "the reason for a failure", reason)
        }
        print("PASS file requests")
    }
}
