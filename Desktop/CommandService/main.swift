import Darwin
import Foundation
import Security
import ApplicationServices

// Both helpers build from this file. `USER_ACCOUNT` makes the one without a sandbox.
#if USER_ACCOUNT
    /// Runs one approved command as the person signed in, with their home, tools, network and
    /// SSH agent. It asks for no privileges, so file permissions and macOS privacy prompts apply.
    private enum Tools {
        static let home = MacCommand.userHome.path
        static let folders =
            ["/.local/bin", "/bin", "/.cargo/bin", "/.bun/bin", "/.deno/bin", "/.volta/bin", "/go/bin"].map {
                home + $0
            }
            + ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/local/sbin"]
            + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]

        static func resolve(_ name: String) -> String? {
            let paths =
                MacCommand.toolPath(name) ? [name] : MacCommand.toolName(name) ? folders.map { $0 + "/" + name } : []
            // A link must not hide a tool that asks for more privileges.
            guard let path = paths.first(where: executable), let real = MacCommand.realPath(path),
                !MacCommand.elevates(path), !MacCommand.elevates(real)
            else { return nil }
            return path
        }

        /// Set here rather than copied, except for the agent socket that macOS gives every login session.
        static func environment() -> [String] {
            var values = [
                "PATH": folders.joined(separator: ":"), "HOME": home, "TMPDIR": NSTemporaryDirectory(),
                "LANG": "en_US.UTF-8", "TERM": "dumb", "NO_COLOR": "1", "PAGER": "cat", "GIT_PAGER": "cat",
                "GIT_TERMINAL_PROMPT": "0", "SHELL": "/bin/zsh",
            ]
            if let entry = getpwuid(getuid()) {
                values["USER"] = String(cString: entry.pointee.pw_name)
                values["LOGNAME"] = values["USER"]
                values["SHELL"] = String(cString: entry.pointee.pw_shell)
            }
            values["SSH_AUTH_SOCK"] = ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"]
            return values.map { $0.key + "=" + $0.value }
        }
    }

    /// Without a sandbox, this helper must answer nothing but the app it is sealed inside.
    private enum Caller {
        /// An ad hoc signature names no developer, so require the exact code of the app on disk.
        /// Nil when that app isn't intact or isn't the one this helper was named for.
        static func requirement() -> String? {
            let suffix = ".usercommands"
            let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
            var code: SecStaticCode?
            var details: CFDictionary?
            guard let service = Bundle.main.bundleIdentifier, service.hasSuffix(suffix),
                SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
                SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess,
                SecCodeCopySigningInformation(code, [], &details) == errSecSuccess,
                let info = details as? [CFString: Any], let hash = info[kSecCodeInfoUnique] as? Data,
                let identifier = info[kSecCodeInfoIdentifier] as? String, identifier + suffix == service,
                MacCommand.toolName(identifier)
            else { return nil }
            return "identifier \"\(identifier)\" and cdhash H\"\(hash.map { String(format: "%02x", $0) }.joined())\""
        }
    }
#else
    /// Runs one reviewed command in the folder the app hands over. App Sandbox limits
    /// this process and everything it starts. It has no network entitlement and its
    /// own container, so it can't reach the app's cookies, pairing key or cache.
    private enum Tools {
        /// `/usr/bin/git` and similar names are `xcrun` shims, which refuse to run in App Sandbox.
        static let developer: String? = [
            "/var/db/xcode_select_link", "/Applications/Xcode.app/Contents/Developer",
            "/Library/Developer/CommandLineTools",
        ].compactMap(MacCommand.realPath).first
        static let folders =
            ["/opt/homebrew/bin"]
            + (developer.map { [$0 + "/Toolchains/XcodeDefault.xctoolchain/usr/bin", $0 + "/usr/bin"] } ?? [])
            + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]

        static func resolve(_ name: String) -> String? {
            guard MacCommand.toolName(name) else { return nil }
            return folders.map { $0 + "/" + name }.first(where: executable)
        }

        /// Nothing from the app's environment or the person's shell setup is passed on.
        static func environment(home: String) -> [String] {
            var values = [
                "PATH": folders.joined(separator: ":"), "HOME": home, "TMPDIR": home + "/", "LANG": "en_US.UTF-8",
                "LC_ALL": "en_US.UTF-8", "TERM": "dumb", "NO_COLOR": "1", "CI": "1", "PAGER": "cat", "GIT_PAGER": "cat",
                "GIT_TERMINAL_PROMPT": "0", "OPENSSL_CONF": "/dev/null", "npm_config_update_notifier": "false",
            ]
            if let developer {
                values["DEVELOPER_DIR"] = developer
                values["SDKROOT"] = [
                    developer + "/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk", developer + "/SDKs/MacOSX.sdk",
                ].first { access($0, R_OK) == 0 }
            }
            return values.map { $0.key + "=" + $0.value }
        }
    }
#endif

private func executable(_ path: String) -> Bool {
    var info = stat()
    return access(path, X_OK) == 0 && stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
}

private final class Runner: NSObject, MacCommandService, @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    private var stopping = false
    private var abandoned = false

    func resolve(_ tool: String, reply: @escaping (String?) -> Void) { reply(Tools.resolve(tool)) }
    func stop() { lock.withLock { stopping = true } }
    func abandon() { lock.withLock { abandoned = true } }

    /// A connection may start one command or file request.
    private func begin() -> Bool {
        lock.withLock {
            defer { used = true }
            return !used
        }
    }

    func accessibility(_ prompt: Bool, reply: @escaping (Bool) -> Void) {
        #if USER_ACCOUNT
        guard begin() else { return reply(false) }
        if prompt {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            reply(AXIsProcessTrustedWithOptions(options as CFDictionary))
        } else { reply(AXIsProcessTrusted()) }
        #else
        reply(false)
        #endif
    }

    func resolveApplication(_ name: String, reply: @escaping (String?) -> Void) {
        #if USER_ACCOUNT
        guard begin() else { return reply(nil) }
        Task { @MainActor in reply(MacApplications.resolve(name)) }
        #else
        reply(nil)
        #endif
    }

    func windowAction(_ args: [String], targetPID: Int32, background: Bool, reply: @escaping (String?, String?) -> Void) {
        #if USER_ACCOUNT
        guard begin() else { return reply(nil, "policy_denied") }
        Thread.detachNewThread {
            do {
                let report = try MacWindowActions.run(args, targetPID: targetPID, background: background, shouldStop: {
                    self.lock.withLock { self.stopping || self.abandoned }
                })
                reply(report, nil)
            }
            catch { reply(nil, (error as? MacWindowActions.Failure)?.rawValue ?? "run_failed") }
        }
        #else
        reply(nil, "policy_denied")
        #endif
    }

    func bringForward(_ pid: Int32, bundle: String, window: String, reply: @escaping (Bool, String?) -> Void) {
        #if USER_ACCOUNT
        guard begin() else { return reply(false, "policy_denied") }
        Thread.detachNewThread {
            do { reply(try MacWindowActions.bringForward(pid, bundle: bundle, window: window), nil) }
            catch { reply(false, (error as? MacWindowActions.Failure)?.rawValue ?? "window_unavailable") }
        }
        #else
        reply(false, "policy_denied")
        #endif
    }

    func file(
        _ action: String, arguments: [String], directory: String, reply: @escaping (String?, String?) -> Void
    ) {
        #if USER_ACCOUNT
            guard begin() else { return reply(nil, nil) }
            Thread.detachNewThread {
                do {
                    reply(try MacAccountFile.run(action: action, arguments: arguments, directory: directory), nil)
                } catch { reply(nil, (error as? MacTaskAction.Failure)?.rawValue) }
            }
        #else
            reply(nil, nil)
        #endif
    }

    func run(
        _ tool: String, arguments: [String], folder: Data, path: String, timeout: Int,
        reply: @escaping (Data?, Data?, Int, Int, Int, Double) -> Void
    ) {
        #if USER_ACCOUNT
            var isFolder: ObjCBool = false
            guard begin(), folder.isEmpty, Tools.resolve(tool) == tool,
                MacCommand(arguments: [tool] + arguments, timeout: timeout, userAccount: true) != nil,
                path.hasPrefix("/"), !path.unicodeScalars.contains(where: MacTaskText.unsuitable),
                FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue
            else { return reply(nil, nil, 0, 0, 0, 0) }
            Thread.detachNewThread { [self] in
                execute(
                    [tool] + arguments, in: path, environment: Tools.environment(), timeout: Double(timeout),
                    reply: reply)
            }
        #else
            var stale = false
            let name = (tool as NSString).lastPathComponent
            guard begin(), MacCommand(arguments: [name] + arguments, timeout: timeout) != nil,
                Tools.resolve(name) == tool,
                let url = try? URL(resolvingBookmarkData: folder, bookmarkDataIsStale: &stale),
                MacCommand.realPath(url.path) == path
            else { return reply(nil, nil, 0, 0, 0, 0) }
            Thread.detachNewThread { [self] in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                guard (try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)) != nil
                else { return reply(nil, nil, 0, 0, 0, 0) }
                defer { try? FileManager.default.removeItem(at: home) }
                execute(
                    [tool] + arguments, in: path, environment: Tools.environment(home: home.path),
                    timeout: Double(timeout), reply: reply)
            }
        #endif
    }

    private func execute(
        _ arguments: [String], in path: String, environment: [String], timeout: Double,
        reply: (Data?, Data?, Int, Int, Int, Double) -> Void
    ) {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { return reply(nil, nil, 0, 0, 0, 0) }
        defer { close(ends[0]) }
        let child = spawn(arguments, in: path, environment: environment, output: ends[1])
        close(ends[1])
        guard let child else { return reply(nil, nil, 0, 0, 0, 0) }
        _ = fcntl(ends[0], F_SETFL, O_NONBLOCK)

        let clock = ContinuousClock()
        let start = clock.now
        var output = Output()
        var ending = MacCommandEnding.exited
        var killAt: ContinuousClock.Instant?
        while true {
            output.read(from: ends[0])
            // Leave the leader unreaped so its process group number can't be reused before the last signal.
            var info = siginfo_t()
            if waitid(P_PID, id_t(child), &info, WEXITED | WNOHANG | WNOWAIT) == 0, info.si_pid == child { break }
            let (stopping, abandoned) = lock.withLock { (self.stopping, self.abandoned) }
            if abandoned {
                killpg(child, SIGKILL)
            } else if let limit = killAt {
                if clock.now >= limit { killpg(child, SIGKILL) }
            } else if stopping || clock.now - start >= .seconds(timeout) {
                ending = stopping ? .stopped : .timedOut
                killpg(child, SIGTERM)
                killAt = clock.now + .seconds(2)
            }
        }
        let elapsed = clock.now - start
        killpg(child, SIGKILL)
        // A process that left the group may still hold the pipe. Don't wait for it.
        let drain = clock.now + .milliseconds(300)
        while !output.closed, clock.now < drain { output.read(from: ends[0]) }
        var status: Int32 = 0
        while waitpid(child, &status, 0) < 0, errno == EINTR {}
        let signal = status & 0x7f
        reply(
            output.head, output.tail, output.total, Int(signal == 0 ? (status >> 8) & 0xff : -signal),
            ending.rawValue, Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    }

    private func spawn(_ arguments: [String], in path: String, environment: [String], output: Int32) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        var all = sigset_t()
        var none = sigset_t()
        sigfillset(&all)
        sigemptyset(&none)
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        guard posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0) == 0,
            posix_spawn_file_actions_adddup2(&actions, output, 1) == 0,
            posix_spawn_file_actions_adddup2(&actions, output, 2) == 0,
            posix_spawn_file_actions_addchdir(&actions, path) == 0,
            posix_spawnattr_setpgroup(&attributes, 0) == 0,
            posix_spawnattr_setsigdefault(&attributes, &all) == 0,
            posix_spawnattr_setsigmask(&attributes, &none) == 0,
            posix_spawnattr_setflags(&attributes, Int16(flags)) == 0
        else { return nil }
        var argv = arguments.map { strdup($0) } + [nil]
        var env = environment.map { strdup($0) } + [nil]
        defer { (argv + env).forEach { free($0) } }
        var child: pid_t = 0
        return posix_spawn(&child, arguments[0], &actions, &attributes, &argv, &env) == 0 ? child : nil
    }
}

private struct Output {
    var head = Data()
    var tail = Data()
    var total = 0
    var closed = false

    /// Keep reading past the limit so a noisy command can't block on a full pipe.
    mutating func read(from file: Int32) {
        if closed {
            usleep(20_000)
            return
        }
        var ready = pollfd(fd: file, events: Int16(POLLIN), revents: 0)
        guard poll(&ready, 1, 50) > 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let count = Darwin.read(file, &buffer, buffer.count)
        if count == 0 { closed = true }
        guard count > 0 else { return }
        total += count
        let room = min(count, MacCommandResult.headLimit - head.count)
        head.append(contentsOf: buffer[0..<room])
        tail.append(contentsOf: buffer[room..<count])
        if tail.count > MacCommandResult.tailLimit { tail = Data(tail.suffix(MacCommandResult.tailLimit)) }
    }
}

private final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        #if USER_ACCOUNT
            // Set on each connection: a service listener has nothing to set it on before it starts.
            guard let requirement = Caller.requirement() else { return false }
            connection.setCodeSigningRequirement(requirement)
        #endif
        let runner = Runner()
        connection.exportedInterface = NSXPCInterface(with: MacCommandService.self)
        connection.exportedObject = runner
        connection.invalidationHandler = { runner.abandon() }
        connection.interruptionHandler = { runner.abandon() }
        connection.resume()
        return true
    }
}

private let delegate = Listener()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
