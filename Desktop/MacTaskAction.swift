import Darwin
import Foundation

/// The request names an operation, never a program, path or command line.
/// The arguments of every system utility live in this binary.
enum MacTaskAction: String, CaseIterable, Sendable {
    case machineInfo = "machine_info"
    case diskSpace = "disk_space"
    case systemUptime = "system_uptime"
    case memoryInfo = "memory_info"
    case listFolder = "list_folder"
    case folderSummary = "folder_summary"
    case readFile = "read_file"
    case fileInfo = "file_info"

    static let byteLimit = 24 * 1024
    static let entryLimit = 256

    var command: [String]? {
        switch self {
        case .machineInfo: ["/usr/bin/sw_vers"]
        case .diskSpace: ["/bin/df", "-h", "/"]
        case .systemUptime: ["/usr/bin/uptime"]
        case .memoryInfo: ["/usr/bin/vm_stat"]
        case .listFolder, .folderSummary, .readFile, .fileInfo: nil
        }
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
        }
    }

    var detail: String {
        if let command { return command.joined(separator: " ") }
        if folder { return "Up to 256 entries at the top level. Skips hidden names and links." }
        if self == .fileInfo { return "Only basic file information. The file contents stay private." }
        return "One UTF-8 text file up to 24 KiB. Choose a file that contains no private information."
    }

    /// Keep errors local and generic. In particular, no paths, stderr or failed reads reach the page.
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
        guard command == nil, let chosen, chosen.isFileURL, chosen.host?.isEmpty != false,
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
    }

    /// Extra safeguards for common credential files. Every other result still needs human review.
    static func allowedName(_ name: String) -> Bool {
        let lower = name.lowercased()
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
        CharacterSet.controlCharacters.contains(value) || CharacterSet.newlines.contains(value)
    }

    static func plainText(_ data: Data) throws -> String {
        guard data.count <= byteLimit else { throw Failure.tooLarge }
        guard let text = String(data: data, encoding: .utf8),
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !text.unicodeScalars.contains(where: { !["\n", "\r", "\t"].contains($0) && unsuitable($0) })
        else { throw Failure.notText }
        let pattern =
            #"(?i)-----BEGIN [^\n]*PRIVATE KEY-----|\bBearer\s+\S+"#
            + #"|(?:password|passwd|private[-_ ]?key|secret|token|authorization|cookie"#
            + #"|api[-_ ]?key|access[-_ ]?key(?:[-_ ]?id)?|client[-_ ]?secret)["']?\s*[:=]"#
            + #"|\b(?:sk-|ghp_|github_pat_|xox[baprs]-)[\w-]{12,}"#
        guard text.range(of: pattern, options: .regularExpression) == nil else { throw Failure.privateData }
        return text
    }
}

struct MacTaskRequest: Sendable {
    let id: String
    let action: MacTaskAction
    let reason: String
    let expires: Date

    init?(_ request: [String: Any], now: Date = Date()) {
        guard request.keys.allSatisfy(["id", "action", "arguments", "reason", "expiresAt"].contains),
            let id = request["id"] as? String, (1...128).contains(id.utf8.count),
            id.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                    || $0 == 45 || $0 == 46 || $0 == 95
            }),
            let key = request["action"] as? String, let action = MacTaskAction(rawValue: key),
            let args = request["arguments"] as? [String], args.isEmpty,
            let reason = request["reason"] as? String, reason.utf8.count <= 2048, reason.count <= 512,
            !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !reason.unicodeScalars.contains(where: MacTaskAction.unsuitable)
        else { return nil }
        var expires = now.addingTimeInterval(90)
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
    }
}
