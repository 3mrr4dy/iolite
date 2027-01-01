import Darwin
import Foundation

/// The arguments of every fixed system utility live in this binary, and a chosen file never
/// comes from the request. `run_command` and the project actions carry arguments that apply
/// in the project folder or account chosen on this Mac, and `mac_app` names one app.
enum MacTaskAction: String, CaseIterable, Sendable {
    case machineInfo = "machine_info"
    case diskSpace = "disk_space"
    case systemUptime = "system_uptime"
    case memoryInfo = "memory_info"
    case listFolder = "list_folder"
    case folderSummary = "folder_summary"
    case readFile = "read_file"
    case fileInfo = "file_info"
    case runCommand = "run_command"
    case shareImage = "mac_share_image"
    case projectList = "project_list"
    case projectRead = "project_read"
    case projectSearch = "project_search"
    case projectWrite = "project_write"
    case macApp = "mac_app"
    case macWindow = "mac_window"

    static let byteLimit = 24 * 1024
    static let entryLimit = 256

    var command: [String]? {
        switch self {
        case .machineInfo: ["/usr/bin/sw_vers"]
        case .diskSpace: ["/bin/df", "-h", "/"]
        case .systemUptime: ["/usr/bin/uptime"]
        case .memoryInfo: ["/usr/bin/vm_stat"]
        case .listFolder, .folderSummary, .readFile, .fileInfo, .runCommand, .projectList, .projectRead,
            .projectSearch, .projectWrite, .shareImage, .macApp, .macWindow:
            nil
        }
    }

    /// Carried out by `MacProjectFiles`, never by `run(chosen:)`.
    var project: Bool {
        [.projectList, .projectRead, .projectSearch, .projectWrite, .shareImage].contains(self)
    }

    var folder: Bool { self == .listFolder || self == .folderSummary }

    var title: String {
        switch self {
        case .machineInfo: "Check this Mac’s version of macOS"
        case .diskSpace: "Check space on the startup disk"
        case .systemUptime: "Check uptime, users and load averages"
        case .memoryInfo: "Check virtual memory statistics"
        case .listFolder: "List names in a folder you choose"
        case .folderSummary: "Count files and bytes in a folder you choose"
        case .readFile: "Read a text file you choose"
        case .fileInfo: "Check a file’s size and modification time"
        case .runCommand: "Run a command in a folder you choose"
        case .projectList: "List a folder in your project"
        case .shareImage: "Share an image from this Mac in the chat"
        case .projectRead: "Read a text file in your project"
        case .projectSearch: "Search for text in your project"
        case .projectWrite: "Save a text file in your project"
        case .macWindow: "Use the front window on this Mac"
        case .macApp: "Open or check an app on this Mac"
        }
    }

    var detail: String {
        if let command { return command.joined(separator: " ") }
        if folder { return "Up to 256 entries at the top level. Skips hidden names and links." }
        switch self {
        case .projectList, .projectSearch:
            return "Only inside the project folder. Skips hidden items, links and files that may hold credentials."
        case .shareImage: return "Copies the original image, including metadata, to the connected Hermes account."
        case .projectRead: return "One UTF-8 text file inside the project folder, up to 24 KiB."
        case .projectWrite:
            return "Creates one text file, or replaces it only if it hasn’t changed since Hermes read it."
        case .macWindow: return "The selected app must be in front."
        case .macApp: return "Only an app in an Applications folder, named by its identifier."
        default: break
        }
        if self == .fileInfo { return "Only basic file information. The file contents stay private." }
        return "One UTF-8 text file up to 24 KiB. Choose a file that contains no private information."
    }

    /// Commands run in the separate helper, never here. Keep errors local and generic. In particular, no paths, stderr or failed reads reach the page.
    func run(chosen: URL?) throws -> String {
        try Task.checkCancellation()
        if let command, chosen == nil {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: command[0])
            task.arguments = Array(command.dropFirst())
            task.environment = ["PATH": "/usr/bin:/bin", "LANG": "C", "LC_ALL": "C"]
            task.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
            task.standardInput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            let pipe = Pipe()
            task.standardOutput = pipe
            try task.run()
            let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5, execute: timeout)
            defer { timeout.cancel() }
            let reader = pipe.fileHandleForReading
            defer { try? reader.close() }
            let output = try Self.readText(reader)
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw Failure.unavailable }
            return output
        }
        guard command == nil, self != .runCommand, !project, self != .macApp,
            let chosen, chosen.isFileURL, chosen.host?.isEmpty != false,
            !chosen.pathComponents.contains(where: { $0.hasPrefix(".") })
        else { throw Failure.unavailable }
        let scoped = chosen.startAccessingSecurityScopedResource()
        defer { if scoped { chosen.stopAccessingSecurityScopedResource() } }
        let flags = O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK | (folder ? O_DIRECTORY : 0)
        let fd = chosen.withUnsafeFileSystemRepresentation { $0.map { Darwin.open($0, flags) } ?? -1 }
        guard fd >= 0 else { throw Failure.unavailable }
        defer { Darwin.close(fd) }
        if folder { return try inspect(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Failure.unavailable }
        if self == .fileInfo {
            let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
            return "Size: \(info.st_size) bytes\nModified: \(ISO8601DateFormatter().string(from: modified))"
        }
        guard Self.allowedName(chosen.lastPathComponent) else { throw Failure.privateData }
        guard info.st_size <= Self.byteLimit else { throw Failure.tooLarge }
        return try Self.readText(FileHandle(fileDescriptor: fd, closeOnDealloc: false))
    }

    private static func readText(_ file: FileHandle) throws -> String {
        var bytes = Data()
        while let chunk = try file.read(upToCount: Self.byteLimit + 1 - bytes.count), !chunk.isEmpty {
            try Task.checkCancellation()
            bytes.append(chunk)
            if bytes.count > Self.byteLimit { throw Failure.tooLarge }
        }
        return try Self.plainText(bytes)
    }

    private func inspect(_ fd: Int32) throws -> String {
        let copy = dup(fd)
        guard copy >= 0 else { throw Failure.unavailable }
        guard let stream = fdopendir(copy) else {
            Darwin.close(copy)
            throw Failure.unavailable
        }
        defer { closedir(stream) }
        var files = 0, folders = 0, bytes: Int64 = 0, examined = 0, used = 0
        var names: [String] = []
        var limited = false
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let item = readdir(stream) else {
                if errno != 0 { throw Failure.unavailable }
                break
            }
            let name = withUnsafeBytes(of: &item.pointee.d_name) {
                String(bytes: $0.prefix(Int(item.pointee.d_namlen)), encoding: .utf8)
            }
            guard name != ".", name != ".." else { continue }
            examined += 1
            if examined > Self.entryLimit {
                limited = true
                break
            }
            guard let name, Self.allowedName(name), !name.unicodeScalars.contains(where: Self.unsuitable) else {
                continue
            }
            var entry = stat()
            guard fstatat(fd, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let kind = entry.st_mode & S_IFMT
            guard kind == S_IFREG || kind == S_IFDIR else { continue }
            if self == .listFolder {
                let line = name + (kind == S_IFDIR ? "/" : "")
                used += line.utf8.count + 1
                if used > Self.byteLimit - 100 {
                    limited = true
                    break
                }
                names.append(line)
            } else if kind == S_IFREG {
                let (size, overflow) = bytes.addingReportingOverflow(entry.st_size)
                guard !overflow else { throw Failure.unavailable }
                bytes = size
                files += 1
            } else {
                folders += 1
            }
        }
        let suffix = limited ? "\nPartial result. More entries were omitted." : ""
        if self == .folderSummary {
            return "Top level only. Files: \(files), folders: \(folders), file bytes: \(bytes)." + suffix
        }
        return (names.isEmpty ? "No shareable entries." : names.sorted().joined(separator: "\n")) + suffix
    }

    enum Failure: String, Error {
        case unavailable = "This Mac couldn’t complete the request. Nothing was shared."
        case tooLarge = "Choose a text file up to 24 KiB. Nothing was shared."
        case privateData = "This item may contain credentials. Choose a different item."
        case notText = "Choose a nonempty UTF-8 text file without hidden control characters."
        case missing = "That file or folder isn’t in the project. Nothing was changed or shared."
        case exists = "A file with that name already exists. Nothing was changed."
        case changed = "The file changed since Hermes read it. Nothing was replaced."
        case unsaved = "This Mac couldn’t save the file. Nothing was changed."
        case conflict = "The file changed while it was being saved. Check it and any hidden copy beside it."
    }

    /// Exclude common credential files from file tools.
    static func allowedName(_ name: String, account: Bool = false) -> Bool {
        let lower = name.lowercased()
        if account { return MacAccountFile.allowedName(lower) }
        if lower.hasPrefix(".") || lower.contains(".env.") { return false }
        if ["pem", "p12", "pfx", "key", "env", "kdbx", "keychain", "keychain-db", "jks", "keystore"].contains(
            (lower as NSString).pathExtension)
        {
            return false
        }
        return ![
            "id_rsa", "id_ed25519", "id_ecdsa", "credentials", "password", "secret", "token", "cookie",
            "wp-config.php", "private_key", "private-key",
        ].contains(where: lower.contains)
    }

    static func unsuitable(_ value: Unicode.Scalar) -> Bool {
        MacTaskText.unsuitable(value)
    }

    static func plainText(_ data: Data) throws -> String {
        guard data.count <= byteLimit else { throw Failure.tooLarge }
        guard let text = String(data: data, encoding: .utf8),
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !text.unicodeScalars.contains(where: { !["\n", "\r", "\t"].contains($0) && unsuitable($0) })
        else { throw Failure.notText }
        guard !MacTaskText.hasCredential(text) else { throw Failure.privateData }
        return text
    }
}

struct MacTaskRequest: Sendable {
    /// The owner's answer to the card in the conversation. It only counts together with an
    /// offer this Mac made for the same operation (`MacTasks.Offer`).
    struct Foreground: Sendable {
        enum Choice: String, Sendable { case once, task, always }
        let ticket: String
        let choice: Choice

        init?(_ raw: Any, scope: String?) {
            guard let fields = raw as? [String: Any], fields.count == 2,
                  let ticket = fields["ticket"] as? String,
                  ticket.range(of: #"\A[a-f0-9]{32}\z"#, options: .regularExpression) != nil,
                  let choice = (fields["choice"] as? String).flatMap(Choice.init(rawValue:)),
                  choice != .task || scope != nil
            else { return nil }
            self.ticket = ticket
            self.choice = choice
        }
    }

    let foreground: Foreground?
    /// The arguments exactly as they came, before a name became an identifier.
    let requested: [String]
    /// Opaque identifier shared by Mac calls from a single attended gateway turn.
    let taskScope: String?
    let id: String
    let action: MacTaskAction
    let reason: String
    /// The whole exchange ends here, including the review of the result.
    let expires: Date
    /// The person must approve by then. Earlier than `expires` for a command or project action,
    /// to leave time to run it.
    let decideBy: Date
    let command: MacCommand?
    let project: MacProjectFiles?
    let accountFile: MacAccountFile?
    let workingDirectory: URL?
    /// The operation and bundle identifier for `MacApplications.run`.
    private(set) var applicationArguments: [String]?

    mutating func resolveApplication(_ id: String) -> Bool {
        guard action == .macApp, let args = applicationArguments, args[1].hasPrefix("name:"),
            MacApplications.valid([args[0], id]) else { return false }
        applicationArguments = [args[0], id]
        return true
    }

    init?(_ request: [String: Any], now: Date = Date(), userAccount: Bool = false) {
        guard request.keys.allSatisfy(["id", "action", "arguments", "reason", "expiresAt", "timeout", "cwd", "taskScope", "foreground"].contains),
            let id = request["id"] as? String, (1...128).contains(id.utf8.count),
            id.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                    || $0 == 45 || $0 == 46 || $0 == 95
            }),
            let key = request["action"] as? String, let action = MacTaskAction(rawValue: key),
            let args = request["arguments"] as? [String],
            action != .shareImage || (userAccount && args.first?.hasPrefix("/") == true),
            let reason = request["reason"] as? String, reason.utf8.count <= 2048, reason.count <= 512,
            !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !reason.unicodeScalars.contains(where: MacTaskAction.unsuitable)
        else { return nil }
        if let raw = request["taskScope"] {
            guard action == .macWindow || action == .macApp,
                  let scope = raw as? String, scope.range(of: #"\A[a-f0-9]{32}\z"#, options: .regularExpression) != nil
            else { return nil }
            taskScope = scope
        } else { taskScope = nil }
        if let raw = request["foreground"] {
            guard action == .macWindow || action == .macApp, let answer = Foreground(raw, scope: taskScope)
            else { return nil }
            foreground = answer
        } else { foreground = nil }
        requested = args
        if let cwd = request["cwd"] {
            guard userAccount, action == .runCommand, let path = cwd as? String, MacAccountFile.validDirectory(path)
            else { return nil }
            workingDirectory = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            workingDirectory = userAccount && action == .runCommand ? MacCommand.userHome : nil
        }
        accountFile =
            userAccount && action.project
            ? MacAccountFile(action, arguments: args, home: MacCommand.userHome.path) : nil
        if action == .runCommand {
            guard let limit = request["timeout"] as? NSNumber, CFGetTypeID(limit) == CFNumberGetTypeID(),
                let seconds = Int(exactly: limit.doubleValue),
                let command = MacCommand(arguments: args, timeout: seconds, userAccount: userAccount),
                !MacTaskText.hasCredential(args.joined(separator: " "))
            else { return nil }
            self.command = command
            project = nil
        } else if action.project {
            guard request["timeout"] == nil,
                let project = userAccount ? accountFile?.file : MacProjectFiles(action, arguments: args)
            else { return nil }
            command = nil
            self.project = project
        } else {
            let valid: Bool
            switch action {
            case .macWindow: valid = userAccount && MacWindowActions.valid(args)
            case .macApp:
                valid = MacApplications.valid(args) || (args.count == 2 && MacApplications.Operation(rawValue: args[0]) != nil
                    && args[1].hasPrefix("name:") && MacApplications.validName(String(args[1].dropFirst(5))))
            default: valid = args.isEmpty
            }
            guard request["timeout"] == nil, valid
            else { return nil }
            command = nil
            project = nil
        }
        applicationArguments = action == .macApp || action == .macWindow ? args : nil
        var expires = now.addingTimeInterval(action == .runCommand || action.project ? 600 : 90)
        if let deadline = request["expiresAt"] {
            guard let seconds = deadline as? NSNumber, seconds.doubleValue.isFinite,
                seconds.doubleValue > now.timeIntervalSince1970
            else { return nil }
            expires = min(expires, Date(timeIntervalSince1970: seconds.doubleValue))
        }
        self.id = id
        self.action = action
        self.reason = reason
        self.expires = expires
        self.decideBy = min(expires, now.addingTimeInterval(120))
    }
}
