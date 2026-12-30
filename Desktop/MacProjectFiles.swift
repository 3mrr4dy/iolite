import CryptoKit
import Darwin
import Foundation

/// File work from a project folder or a directory resolved by the account helper. Operations use relative
/// paths only, and every one is opened from that folder's descriptor without following links.
struct MacProjectFiles: Equatable, Sendable {
    enum Operation: Equatable, Sendable {
        case list
        case read
        case shareImage
        case search(String)
        /// `replacing` is the sha256 a read returned. Without it the file must not exist yet.
        case write(String, replacing: String?)
    }

    static let writeLimit = 16 * 1024
    /// Leaves room for the digest above the text.
    static let readLimit = MacTaskAction.byteLimit - 128
    private static let depthLimit = 16
    private static let folderLimit = 4096
    private static let searchEntryLimit = 20_000
    private static let searchFileLimit = 512 * 1024
    private static let searchByteLimit = 32 * 1024 * 1024
    private static let matchLimit = 200
    /// Skipped inside a search because they would use up its limits. Name one as the path to search it.
    private static let dependencies: Set = ["node_modules", "DerivedData", "Pods", "__pycache__"]

    let path: String
    let operation: Operation
    private let account: Bool

    var writes: Bool {
        if case .write = operation { return true }
        return false
    }

    init?(_ action: MacTaskAction, arguments: [String], account: Bool = false) {
        guard let path = arguments.first else { return nil }
        switch (action, arguments.count) {
        case (.projectList, 1): operation = .list
        case (.projectRead, 1): operation = .read
        case (.shareImage, 1) where account:
            guard ["png", "jpg", "jpeg", "webp", "gif"].contains((path as NSString).pathExtension.lowercased())
            else { return nil }
            operation = .shareImage
        case (.projectSearch, 2):
            let needle = arguments[1]
            guard needle.utf8.count <= 256, !needle.trimmingCharacters(in: .whitespaces).isEmpty,
                !needle.unicodeScalars.contains(where: MacTaskText.unsuitable), !MacTaskText.hasCredential(needle)
            else { return nil }
            operation = .search(needle)
        case (.projectWrite, 3):
            let expected = arguments[2]
            guard arguments[1].utf8.count <= Self.writeLimit, (try? Self.text(Data(arguments[1].utf8))) != nil,
                expected == "new"
                    || expected.utf8.count == 64
                        && expected.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { return nil }
            operation = .write(arguments[1], replacing: expected == "new" ? nil : expected)
        default: return nil
        }
        let root = path == "." && (action == .projectList || action == .projectSearch)
        guard root || Self.allowedPath(path, account: account) else { return nil }
        self.account = account
        self.path = path
    }

    /// Everything the request would do, with the exact text it would save.
    var review: String {
        switch operation {
        case .list: return "List: \(path)"
        case .shareImage: return "Share original image: \(path)"
        case .read: return "Read: \(path)"
        case .search(let needle): return "Search in: \(path)\nExact text: \(needle)"
        case .write(let content, let expected):
            let target = expected.map { "Replace: \(path)\nOnly if its sha256 is still: \($0)" } ?? "Create: \(path)"
            let size = content.utf8.count
            return target + (size == 0 ? "\nThe file will be empty." : "\nFull contents, \(size) bytes:\n\n" + content)
        }
    }

    /// `workspace` must come from `MacCommand.workspace`. An error from a write means the file wasn't
    /// changed, except `conflict`, which says to check it.
    func run(in workspace: URL) throws -> String {
        try run(in: workspace, beforeCommit: {})
    }

    /// `beforeCommit` lets the checks change the file at the last moment.
    func run(in workspace: URL, beforeCommit: () throws -> Void) throws -> String {
        try Task.checkCancellation()
        guard workspace.isFileURL, workspace.host?.isEmpty != false,
            account || !workspace.pathComponents.contains(where: { $0.hasPrefix(".") })
        else { throw Failure.unavailable }
        let scoped = workspace.startAccessingSecurityScopedResource()
        defer { if scoped { workspace.stopAccessingSecurityScopedResource() } }
        let root = workspace.withUnsafeFileSystemRepresentation {
            $0.map { Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC) } ?? -1
        }
        guard root >= 0 else { throw Failure.unavailable }
        defer { Darwin.close(root) }
        switch operation {
        case .list: return try list(root)
        case .shareImage:
            // macOS screenshots use a narrow space before AM/PM. Some chat clients normalize it.
            let fd: Int32
            do {
                fd = try Self.open(path, in: root, S_IFREG).fd
            } catch Failure.missing where path.hasPrefix("Screenshot ") && (path.hasSuffix(" AM.png") || path.hasSuffix(" PM.png")) {
                let name = String(path.dropLast(7)) + "\u{202F}" + path.suffix(6)
                fd = try Self.open(name, in: root, S_IFREG).fd
            }
            defer { Darwin.close(fd) }
            let bytes = try Self.contents(fd, limit: 8 * 1024 * 1024)
            guard bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) || bytes.starts(with: [255, 216, 255])
                || bytes.starts(with: "GIF87a".utf8) || bytes.starts(with: "GIF89a".utf8)
                || (bytes.starts(with: "RIFF".utf8) && bytes.dropFirst(8).starts(with: "WEBP".utf8))
            else { throw Failure.unavailable }
            return bytes.base64EncodedString()
        case .read:
            let fd = try Self.open(path, in: root, S_IFREG).fd
            defer { Darwin.close(fd) }
            let data = try Self.contents(fd, limit: Self.readLimit)
            return "sha256: \(Self.digest(data))\nbytes: \(data.count)\n\n" + (try Self.text(data))
        case .search(let needle): return try search(needle, in: root)
        case .write(let content, let expected):
            return try write(Data(content.utf8), replacing: expected, in: root, beforeCommit: beforeCommit)
        }
    }

    private typealias Failure = MacTaskAction.Failure

    // MARK: Paths and files

    private static func allowedPath(_ path: String, account: Bool) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return path.utf8.count <= 512 && parts.count <= depthLimit && !MacTaskText.hasCredential(path)
            && parts.allSatisfy { !$0.isEmpty && $0.utf8.count <= 255 && allowedName(String($0), account: account) }
    }

    /// Dot files may be named directly in account mode. Recursive scans skip them.
    private static func allowedName(_ name: String, account: Bool = false) -> Bool {
        MacTaskAction.allowedName(name, account: account)
            && !name.unicodeScalars.contains(where: MacTaskText.unsuitable)
    }

    /// Ordinary files and folders on the project's own disk. A second hard link could be a
    /// file outside the project, and a file still in the cloud would start a download.
    private static func plain(_ info: stat, on device: dev_t) -> Bool {
        let kind = info.st_mode & S_IFMT
        return info.st_dev == device && info.st_flags & UInt32(SF_DATALESS) == 0
            && (kind == S_IFDIR || kind == S_IFREG && info.st_nlink == 1)
    }

    private static func open(
        _ path: String, in root: Int32, _ kind: mode_t, access: Int32 = O_RDONLY
    ) throws -> (fd: Int32, info: stat) {
        var base = stat()
        guard fstat(root, &base) == 0 else { throw Failure.unavailable }
        let flags = access | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK | (kind == S_IFDIR ? O_DIRECTORY : 0)
        let fd = openat(root, path, flags)
        guard fd >= 0 else { throw errno == ENOENT ? Failure.missing : .unavailable }
        var info = stat()
        // The disk may ignore case, so a name could reach a file whose real name isn't allowed.
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == kind, plain(info, on: base.st_dev),
            let place = location(root), location(fd) == (path == "." ? place : (place == "/" ? "" : place) + "/" + path)
        else {
            Darwin.close(fd)
            throw Failure.unavailable
        }
        return (fd, info)
    }

    private static func location(_ fd: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return fcntl(fd, F_GETPATH, &buffer) == 0 ? String(cString: buffer) : nil
    }

    private static func contents(_ fd: Int32, limit: Int) throws -> Data {
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        var data = Data()
        while let chunk = try file.read(upToCount: limit + 1 - data.count), !chunk.isEmpty {
            try Task.checkCancellation()
            data.append(chunk)
            if data.count > limit { throw Failure.tooLarge }
        }
        return data
    }

    /// Exact text or nothing: a changed or hidden character would be saved back by the next write.
    private static func text(_ data: Data) throws -> String {
        if data.isEmpty { return "" }
        guard let text = String(validating: data, as: UTF8.self),
            !text.unicodeScalars.contains(where: { !["\n", "\r", "\t"].contains($0) && MacTaskText.unsuitable($0) })
        else { throw Failure.notText }
        guard !MacTaskText.hasCredential(text) else { throw Failure.privateData }
        return text
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private struct Entry {
        let name: String
        let folder: Bool
        let size: Int64
    }

    private static func entries(_ fd: Int32, account: Bool) throws -> (items: [Entry], omitted: Bool, limited: Bool) {
        var base = stat()
        let copy = dup(fd)
        guard copy >= 0 else { throw Failure.unavailable }
        guard fstat(fd, &base) == 0, let stream = fdopendir(copy) else {
            Darwin.close(copy)
            throw Failure.unavailable
        }
        defer { closedir(stream) }
        var items: [Entry] = []
        var omitted = false, examined = 0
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
            if examined > folderLimit { return (items.sorted { $0.name < $1.name }, omitted, true) }
            var info = stat()
            guard let name, !name.hasPrefix("."), allowedName(name, account: account),
                fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                plain(info, on: base.st_dev)
            else {
                omitted = true
                continue
            }
            items.append(Entry(name: name, folder: info.st_mode & S_IFMT == S_IFDIR, size: info.st_size))
        }
        return (items.sorted { $0.name < $1.name }, omitted, false)
    }

    // MARK: Operations

    private func list(_ root: Int32) throws -> String {
        let fd = try Self.open(path, in: root, S_IFDIR).fd
        defer { Darwin.close(fd) }
        var (items, omitted, limited) = try Self.entries(fd, account: account)
        var lines: [String] = []
        var used = 0
        for item in items {
            let line = item.folder ? item.name + "/" : "\(item.name)\t\(item.size) bytes"
            used += line.utf8.count + 1
            guard lines.count < MacTaskAction.entryLimit, used <= MacTaskAction.byteLimit - 256 else {
                limited = true
                break
            }
            lines.append(line)
        }
        if lines.isEmpty { lines = ["No shareable entries."] }
        if omitted { lines.append("[Hidden, linked, special or private items were left out.]") }
        if limited { lines.append("[Partial result. More entries were omitted.]") }
        return lines.joined(separator: "\n")
    }

    private struct Search {
        let needle: Data
        let account: Bool
        var lines: [String] = []
        var used = 0, entries = 0, bytes = 0
        var skipped = false, limited = false, closed = false
        /// Nothing more can be searched or shown.
        var full: Bool {
            closed || entries >= searchEntryLimit || bytes >= searchByteLimit
        }
    }

    private func search(_ needle: String, in root: Int32) throws -> String {
        var state = Search(needle: Data(needle.utf8), account: account)
        do {
            let fd = try Self.open(path, in: root, S_IFDIR).fd
            defer { Darwin.close(fd) }
            let depth = path == "." ? 0 : path.split(separator: "/").count
            try Self.search(folder: fd, at: path == "." ? "" : path + "/", depth: depth, &state)
        } catch Failure.unavailable where path != "." {
            let (fd, info) = try Self.open(path, in: root, S_IFREG)
            defer { Darwin.close(fd) }
            try Self.search(file: fd, size: info.st_size, at: path, &state)
        }
        var lines = state.lines.isEmpty ? ["No matches."] : state.lines
        if state.skipped {
            lines.append(
                "[Some items weren’t searched or shown: hidden, linked, private, dependency, large or not text.]")
        }
        if state.limited { lines.append("[Partial result. Search a smaller folder or more specific text.]") }
        return lines.joined(separator: "\n")
    }

    private static func search(folder: Int32, at prefix: String, depth: Int, _ state: inout Search) throws {
        let (items, omitted, limited) = try entries(folder, account: state.account)
        if omitted { state.skipped = true }
        if limited { state.limited = true }
        var base = stat()
        guard fstat(folder, &base) == 0 else { throw Failure.unavailable }
        // Files first, so one deep folder can't hide matches beside it.
        for item in items.filter({ !$0.folder }) + items.filter(\.folder) {
            try Task.checkCancellation()
            if state.full {
                state.limited = true
                return
            }
            state.entries += 1
            if item.folder && (dependencies.contains(item.name) || depth + 1 >= depthLimit) {
                state.skipped = true
                continue
            }
            let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | (item.folder ? O_DIRECTORY : 0)
            let fd = openat(folder, item.name, flags)
            guard fd >= 0 else {
                state.skipped = true
                continue
            }
            defer { Darwin.close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, plain(info, on: base.st_dev),
                (info.st_mode & S_IFMT == S_IFDIR) == item.folder
            else {
                state.skipped = true
                continue
            }
            do {
                if item.folder {
                    try search(folder: fd, at: prefix + item.name + "/", depth: depth + 1, &state)
                } else {
                    try search(file: fd, size: info.st_size, at: prefix + item.name, &state)
                }
            } catch let error as CancellationError {
                throw error
            } catch {
                state.skipped = true
            }
        }
    }

    private static func search(file: Int32, size: Int64, at path: String, _ state: inout Search) throws {
        guard size <= searchFileLimit else {
            state.skipped = true
            return
        }
        let data = try contents(file, limit: searchFileLimit)
        state.bytes += data.count
        guard data.range(of: state.needle) != nil else { return }
        // The lines of a key look like nothing on their own.
        guard !data.contains(0), data.range(of: Data("PRIVATE KEY-----".utf8)) == nil else {
            state.skipped = true
            return
        }
        for (index, bytes) in data.split(separator: 10, omittingEmptySubsequences: false).enumerated() {
            guard let match = bytes.range(of: state.needle) else { continue }
            let line = bytes.last == 13 ? bytes.dropLast() : bytes
            // Judge the whole line before cutting it: half a secret may no longer look like one.
            guard let text = String(validating: line, as: UTF8.self), !MacTaskText.hasCredential(text),
                !text.unicodeScalars.contains(where: { $0 != "\t" && MacTaskText.unsuitable($0) })
            else {
                state.skipped = true
                continue
            }
            var shown = text
            if line.count > 400 {
                let start = max(line.startIndex, match.lowerBound - 80)
                let end = min(line.endIndex, match.upperBound + 200)
                // Drop the pieces of a character cut at either end.
                shown =
                    "…"
                    + String(decoding: line[start..<end], as: UTF8.self)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\u{FFFD}")) + "…"
            }
            let result = "\(path):\(index + 1): \(shown)"
            guard state.lines.count < matchLimit,
                state.used + result.utf8.count + 1 <= MacTaskAction.byteLimit - 512
            else {
                state.limited = true
                state.closed = true
                return
            }
            state.used += result.utf8.count + 1
            state.lines.append(result)
        }
    }

    /// Saves beside the file, then exchanges the two names in one step. The file that comes out
    /// is checked again, so an edit made in between is put back instead of lost.
    private func write(
        _ data: Data, replacing expected: String?, in root: Int32, beforeCommit: () throws -> Void
    ) throws -> String {
        let parts = path.split(separator: "/").map(String.init)
        let name = parts[parts.count - 1]
        let folder = try Self.open(
            parts.count == 1 ? "." : parts.dropLast().joined(separator: "/"), in: root, S_IFDIR
        ).fd
        defer { Darwin.close(folder) }

        var original: (fd: Int32, info: stat)?
        defer { if let original { Darwin.close(original.fd) } }
        if let expected {
            // Opened for writing so a read-only file is refused, though nothing is written to it.
            let found = try Self.open(name, in: folder, S_IFREG, access: O_RDWR)
            original = found
            guard let old = try? Self.contents(found.fd, limit: Self.readLimit), Self.digest(old) == expected else {
                throw Failure.changed
            }
        } else {
            var info = stat()
            if fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { throw Failure.exists }
            guard errno == ENOENT else { throw Failure.unsaved }
        }

        let draft = ".usual-bot-\(UUID().uuidString)"
        let fd = openat(
            folder, draft, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, original == nil ? 0o644 : 0o600)
        guard fd >= 0 else { throw Failure.unsaved }
        defer { Darwin.close(fd) }
        var discard = true
        defer { if discard { unlinkat(folder, draft, 0) } }
        do { try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data) } catch {
            throw Failure.unsaved
        }
        if let original {
            // Tags and similar are kept where the system allows it. Permissions must carry over.
            _ = fcopyfile(original.fd, fd, nil, copyfile_flags_t(COPYFILE_XATTR))
            guard fcopyfile(original.fd, fd, nil, copyfile_flags_t(COPYFILE_ACL)) == 0,
                fchmod(fd, original.info.st_mode & 0o777) == 0
            else { throw Failure.unsaved }
        }
        var saved = stat()
        guard fsync(fd) == 0, fstat(fd, &saved) == 0 else { throw Failure.unsaved }
        try beforeCommit()
        try Task.checkCancellation()

        if let expected {
            let swap = { renameatx_np(folder, draft, folder, name, UInt32(RENAME_SWAP)) == 0 }
            guard swap() else { throw errno == ENOENT ? Failure.changed : .unsaved }
            // From here `draft` names the previous file.
            if !Self.matches(draft, in: folder, expected) {
                discard = false
                guard swap() else { throw Failure.conflict }
                var info = stat()
                guard fstatat(folder, draft, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_ino == saved.st_ino else {
                    throw Failure.conflict
                }
                discard = true
                throw Failure.changed
            }
        } else {
            guard renameatx_np(folder, draft, folder, name, UInt32(RENAME_EXCL)) == 0 else {
                throw errno == EEXIST ? Failure.exists : .unsaved
            }
            discard = false
        }
        return "\(expected == nil ? "Created" : "Updated") \(path)\nsha256: \(Self.digest(data))\nbytes: \(data.count)"
    }

    /// Ignores cancellation: once the names are exchanged, this decides which file stays.
    private static func matches(_ name: String, in folder: Int32, _ expected: String) -> Bool {
        let fd = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
            info.st_size <= readLimit,
            let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: readLimit + 1)
        else { return false }
        return digest(data) == expected
    }
}
