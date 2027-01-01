import Foundation

/// A command is a tool name and literal arguments, never a line for a shell to
/// interpret. This Mac chooses the folder and which installed tool the name means.
/// With `userAccount`, it may also be an absolute program path or a shell line, and
/// runs as the person signed in to this Mac. Only a choice made on this Mac may set that.
struct MacCommand: Equatable, Sendable {
    static let timeouts = 1...300
    let arguments: [String]
    let timeout: Int
    let userAccount: Bool

    init?(arguments: [String], timeout: Int, userAccount: Bool = false) {
        guard Self.timeouts.contains(timeout), (1...64).contains(arguments.count),
            arguments.reduce(0, { $0 + $1.utf8.count }) <= (userAccount ? 16 * 1024 : 4096),
            let program = arguments.first
        else { return nil }
        if userAccount {
            // A shell line may span lines. `review` shows those breaks as escapes.
            guard Self.toolName(program) || Self.toolPath(program), !Self.elevates(program),
                !arguments.dropFirst().contains(where: {
                    $0.unicodeScalars.contains { $0 != "\n" && $0 != "\t" && MacTaskText.unsuitable($0) }
                })
            else { return nil }
        } else {
            guard !arguments.contains(where: { $0.unicodeScalars.contains(where: MacTaskText.unsuitable) }),
                Self.toolName(program), !Self.refused.contains(program.lowercased())
            else { return nil }
            // A shell may run a script the person can open. It may not take a program as text.
            if Self.shells.contains(program.lowercased()) {
                guard arguments.count > 1, let first = arguments[1].first, first != "-", first != "+"
                else { return nil }
            }
        }
        self.arguments = arguments
        self.timeout = timeout
        self.userAccount = userAccount
    }

    /// The signed-in person's home, not this app's sandbox container.
    static var userHome: URL {
        guard let entry = getpwuid(getuid()) else { return FileManager.default.homeDirectoryForCurrentUser }
        return URL(fileURLWithPath: String(cString: entry.pointee.pw_dir), isDirectory: true)
    }

    /// Only for a user account command. A relative path would depend on the working folder.
    static func toolPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.hasSuffix("/") && path.utf8.count <= 1024
            && !path.unicodeScalars.contains(where: MacTaskText.unsuitable)
            && !path.split(separator: "/").contains { $0 == "." || $0 == ".." }
    }

    /// Stops a direct request for more privileges. A shell line can still name one of these,
    /// but it has no terminal or password to give, so macOS stays the boundary.
    static func elevates(_ program: String) -> Bool {
        ["sudo", "su", "login", "doas"].contains((program as NSString).lastPathComponent.lowercased())
    }

    static func toolName(_ name: String) -> Bool {
        name.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._+-]{0,63}\z"#, options: .regularExpression) != nil
    }

    private static let shells: Set = ["sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "fish"]
    /// These ask another process to act outside the helper's sandbox, or ask for more privileges.
    /// The sandbox is the boundary. This list only stops requests that should never reach review.
    private static let refused: Set = [
        "sudo", "su", "login", "doas", "osascript", "open", "launchctl", "security", "sandbox-exec", "automator",
        "shortcuts", "at", "crontab",
    ]

    /// One argument per line, quoted, so spaces and empty values stay visible.
    func review(tool: String) -> String {
        ([tool] + arguments.dropFirst()).map(Self.quoted).joined(separator: "\n")
    }

    private static func quoted(_ value: String) -> String {
        "\""
            + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t") + "\""
    }

    /// A project folder, not a whole home, disk, system or hidden location.
    static func workspace(_ url: URL) -> URL? {
        guard url.isFileURL, url.host?.isEmpty != false, let path = realPath(url.path), let entry = getpwuid(getuid()),
            let home = realPath(String(cString: entry.pointee.pw_dir)),
            !path.unicodeScalars.contains(where: MacTaskText.unsuitable)
        else { return nil }
        let parts = path.split(separator: "/")
        guard !parts.isEmpty, !parts.contains(where: { $0.hasPrefix(".") }),
            !(home + "/").hasPrefix(path + "/"), path != home + "/Library", !path.hasPrefix(home + "/Library/"),
            !(parts[0] == "Volumes" && parts.count < 3),
            !["System", "Library", "Applications", "usr", "bin", "sbin", "private", "opt", "cores"]
                .contains(String(parts[0]))
        else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

enum MacCommandEnding: Int { case exited, timedOut, stopped }

/// The helper keeps the start and end of long output. Everything here is untrusted.
struct MacCommandResult {
    static let headLimit = 8 * 1024
    static let tailLimit = 14 * 1024

    let head: Data
    let tail: Data
    let total: Int
    let status: Int
    let ending: MacCommandEnding
    let seconds: Double

    /// The exact text shown for review and, only after a second approval, shared.
    var report: String {
        let ended =
            switch ending {
            case .exited: status < 0 ? "Ended by signal \(-status)" : "Exit status: \(status)"
            case .timedOut: "Stopped at the time limit. It may have finished only part of its work."
            case .stopped: "Stopped on this Mac. It may have finished only part of its work."
            }
        let omitted = max(0, total - head.count - tail.count)
        var body = MacTaskText.cleaned(omitted > 0 ? head : head + tail, cut: omitted > 0 ? .end : nil)
        if omitted > 0 {
            body = Self.bounded(body, to: Self.headLimit, keepEnd: false)
            body += "\n[Part of the output was left out here.]\n"
            body += Self.bounded(MacTaskText.cleaned(tail, cut: .start), to: Self.tailLimit, keepEnd: true)
        } else {
            body = Self.bounded(body, to: Self.headLimit + Self.tailLimit, keepEnd: true)
        }
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { body = "No output." }
        return "\(ended)\nTime: \(String(format: "%.1f", seconds)) s\n\n" + body
    }

    /// Replacing invalid bytes or hiding a line can lengthen text, so bound it again.
    private static func bounded(_ text: String, to limit: Int, keepEnd: Bool) -> String {
        guard text.utf8.count > limit else { return text }
        var used = 0
        let fits: (Character) -> Bool = {
            used += String($0).utf8.count
            return used <= limit
        }
        return keepEnd ? String(text.reversed().prefix(while: fits).reversed()) : String(text.prefix(while: fits))
    }
}

/// Two helpers speak this. The project helper is a separate sandbox: no network, and none of
/// this app's saved data. The user account helper has no sandbox. It answers only this app.
@objc protocol MacCommandService {
    func resolve(_ tool: String, reply: @escaping (String?) -> Void)
    func run(
        _ tool: String, arguments: [String], folder: Data, path: String, timeout: Int,
        reply: @escaping (Data?, Data?, Int, Int, Int, Double) -> Void)
    func file(_ action: String, arguments: [String], directory: String, reply: @escaping (String?, String?) -> Void)
    func resolveApplication(_ name: String, reply: @escaping (String?) -> Void)
    func windowAction(_ args: [String], targetPID: Int32, background: Bool, reply: @escaping (String?, String?) -> Void)
    func bringForward(_ pid: Int32, bundle: String, window: String, reply: @escaping (Bool, String?) -> Void)
    func accessibility(_ prompt: Bool, reply: @escaping (Bool) -> Void)
    func stop()
}

/// One connection serves one command or file request. Invalidating it ends the command's
/// process group. Get the person's approval on this Mac before using `userAccount`.
final class MacCommandSession: @unchecked Sendable {
    enum Failure: Error {
        case unavailable
        /// The raw value of the `MacTaskAction.Failure` that the file request ended with.
        case file(String)
        case window(String)
    }
    private let connection: NSXPCConnection
    private let userAccount: Bool

    init(userAccount: Bool = false) {
        self.userAccount = userAccount
        connection = NSXPCConnection(
            serviceName: (Bundle.main.bundleIdentifier ?? "") + (userAccount ? ".usercommands" : ".commands"))
        connection.remoteObjectInterface = NSXPCInterface(with: MacCommandService.self)
        connection.resume()
    }

    func resolve(_ command: MacCommand) async throws -> String {
        guard command.userAccount == userAccount else { throw Failure.unavailable }
        let path: String? = try await call { service, reply in
            service.resolve(command.arguments[0]) { reply(.success($0)) }
        }
        guard let path else { throw Failure.unavailable }
        return path
    }

    func run(_ command: MacCommand, tool: String, in folder: URL) async throws -> MacCommandResult {
        guard command.userAccount == userAccount, folder.isFileURL else { throw Failure.unavailable }
        // A plain bookmark is how a sandboxed app hands one chosen folder to its own helper.
        // The user account helper opens the path itself, with the person's own permissions.
        let scoped = !userAccount && folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let grant = userAccount ? Data() : try folder.bookmarkData()
        return try await call { service, reply in
            service.run(
                tool, arguments: Array(command.arguments.dropFirst()), folder: grant, path: folder.path,
                timeout: command.timeout
            ) { head, tail, total, status, ending, seconds in
                guard let head, let tail, let ending = MacCommandEnding(rawValue: ending) else {
                    return reply(.failure(Failure.unavailable))
                }
                let result = MacCommandResult(
                    head: head, tail: tail, total: total, status: status, ending: ending, seconds: seconds)
                reply(.success(result))
            }
        }
    }

    /// Runs `MacAccountFile` in the user account helper and returns its text unchanged. Any
    /// failure throws. A write whose session was closed or cancelled may still have been saved.
    func file(action: String, arguments: [String], directory: String) async throws -> String {
        guard userAccount else { throw Failure.unavailable }
        return try await call { service, reply in
            service.file(action, arguments: arguments, directory: directory) { text, reason in
                if let text { return reply(.success(text)) }
                reply(.failure(reason.map(Failure.file) ?? Failure.unavailable))
            }
        }
    }

    func resolveApplication(_ name: String) async throws -> String? {
        guard userAccount else { throw Failure.unavailable }
        return try await call { service, reply in
            service.resolveApplication(name) { reply(.success($0)) }
        }
    }

    func windowAction(_ args: [String], targetPID: pid_t, background: Bool = false) async throws -> String {
        guard userAccount else { throw Failure.unavailable }
        return try await call { service, reply in
            service.windowAction(args, targetPID: targetPID, background: background) { result, error in
                if let result { reply(.success(result)) }
                else { reply(.failure(Failure.window(error ?? "run_failed"))) }
            }
        }
    }

    /// Whether that exact process is now in front. The caller checks the person's permission first.
    func bringForward(_ pid: pid_t, _ bundle: String, window: String) async throws -> Bool {
        guard userAccount else { throw Failure.unavailable }
        return try await call { service, reply in
            service.bringForward(pid, bundle: bundle, window: window) { raised, failure in
                if let failure { reply(.failure(Failure.window(failure))) }
                else { reply(.success(raised)) }
            }
        }
    }

    /// The prompt is requested only by the local button in Settings.
    func accessibility(prompt: Bool = false) async throws -> Bool {
        guard userAccount else { throw Failure.unavailable }
        return try await call { service, reply in
            service.accessibility(prompt) { reply(.success($0)) }
        }
    }

    func stop() {
        (connection.remoteObjectProxyWithErrorHandler { _ in } as? MacCommandService)?.stop()
    }

    func close() { connection.invalidate() }

    private func call<Value>(
        _ body: (MacCommandService, @escaping (Result<Value, Error>) -> Void) -> Void
    ) async throws -> Value {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let once = Once(continuation)
                let proxy = connection.remoteObjectProxyWithErrorHandler { once.resume(.failure($0)) }
                guard let service = proxy as? MacCommandService else {
                    return once.resume(.failure(Failure.unavailable))
                }
                body(service, once.resume)
            }
        } onCancel: {
            close()
        }
    }

    private final class Once<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value, Error>?
        init(_ continuation: CheckedContinuation<Value, Error>) { self.continuation = continuation }
        func resume(_ result: Result<Value, Error>) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(with: result)
        }
    }
}

enum MacTaskText {
    enum Cut { case start, end }

    static func unsuitable(_ value: Unicode.Scalar) -> Bool {
        CharacterSet.controlCharacters.contains(value) || CharacterSet.newlines.contains(value)
    }

    /// Common credential shapes. Human review still decides what leaves this Mac.
    static let credential =
        #"(?i)-----BEGIN [^\n]*PRIVATE KEY-----|\bBearer\s+\S+"#
        + #"|(?:password|passwd|private[-_ ]?key|secret|token|authorization|cookie"#
        + #"|api[-_ ]?key|access[-_ ]?key(?:[-_ ]?id)?|client[-_ ]?secret)["']?\s*[:=]"#
        + #"|\b(?:sk-|ghp_|github_pat_|xox[baprs]-|npm_|glpat-)[\w-]{12,}"#
        + #"|\bAKIA[A-Z0-9]{16}\b|\beyJ[\w-]{10,}\.[\w-]{10,}\.|://[^\s/:@]*:[^\s/@]+@"#

    static func hasCredential(_ text: String) -> Bool {
        text.range(of: credential, options: .regularExpression) != nil
    }

    /// Make command output plain, and hide lines that look like credentials. A line cut
    /// by the size limit is dropped: half a secret may no longer look like one.
    static func cleaned(_ data: Data, cut: Cut?) -> String {
        var text = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(
                of: "\u{1B}(?:\\[[0-?]*[ -/]*[@-~]|\\][^\u{7}\u{1B}]*(?:\u{7}|\u{1B}\\\\)|[@-Z\\\\^_])", with: "",
                options: .regularExpression
            )
            .replacingOccurrences(of: "\r", with: "\n")
        text.unicodeScalars.removeAll { $0 != "\n" && $0 != "\t" && unsuitable($0) }
        var lines = text.components(separatedBy: "\n")
        switch cut {
        case .start: lines.removeFirst()
        case .end: lines.removeLast()
        case nil: break
        }
        let note = "[A line that may contain a credential was hidden.]"
        var kept: [String] = []
        var inKey = false
        for line in lines {
            if line.contains("-----END ") && line.contains("PRIVATE KEY") {
                // Its beginning may have been left out with the middle of the output.
                if !inKey { kept.removeAll() }
                inKey = false
                kept.append(note)
            } else if inKey {
                continue
            } else if line.contains("-----BEGIN ") && line.contains("PRIVATE KEY") {
                inKey = true
            } else if hasCredential(line)
                || line.range(of: #"^\s*[A-Za-z0-9+/]{60,}={0,2}\s*$"#, options: .regularExpression) != nil
            {
                kept.append(note)
            } else {
                kept.append(line)
            }
        }
        if inKey { kept.append(note) }
        return kept.joined(separator: "\n")
    }
}
