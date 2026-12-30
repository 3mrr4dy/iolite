import Foundation

/// Parse a user-account file request in both the UI and the local helper.
/// Keep paths literal. Only the helper resolves the working directory on disk.
struct MacAccountFile: Sendable {
    let directory: String
    let arguments: [String]
    let file: MacProjectFiles

    /// Partial words in source names such as Tokenizer.swift are ordinary file names.
    private static let privateNames: Set<String> = [
        ".", "..", ".env", ".ssh", ".aws", ".gnupg", ".kube", ".azure", ".password-store", "keychains",
        ".netrc", ".npmrc", ".pypirc", ".pgpass", ".my.cnf", ".git-credentials", ".vault-token",
        "wp-config.php", "cookies.binarycookies", "login data", "key4.db", "logins.json", "paired-mac.json",
    ]
    private static let privateMatch = try! NSRegularExpression(
        pattern:
            #"\A(?:id_(?:rsa|dsa|ecdsa|ed25519)(?:_sk)?|\.?(?:credentials?|passwords?|secrets?|(?:access|auth|api)?[-_]?tokens?|cookies?|private[-_]?key)(?:\.(?:json|ya?ml|toml|ini|cfg|conf|txt|csv|xml|plist|db|sqlite3?))?)\z"#
    )
    static func allowedName(_ name: String) -> Bool {
        guard !privateNames.contains(name), !name.hasPrefix(".env."),
            !["pem", "p12", "pfx", "key", "env", "kdbx", "keychain", "keychain-db", "jks", "keystore"]
                .contains((name as NSString).pathExtension)
        else { return false }
        return privateMatch.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) == nil
    }

    private static func allowedPath(_ path: String) -> Bool {
        let lower = path.lowercased() + "/"
        return !["/.docker/config.json/", "/.config/gh/hosts.yml/", "/.config/gcloud/", "/.cargo/credentials.toml/"]
            .contains(where: lower.contains) && lower.split(separator: "/").allSatisfy { allowedName(String($0)) }
    }

    static func validDirectory(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path.utf8.count <= 1024,
            !path.unicodeScalars.contains(where: MacTaskText.unsuitable)
        else { return false }
        if path == "/" { return true }
        return path.dropFirst().split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0 != "." && $0 != ".."
                && $0.utf8.count <= 255
        }
    }

    init?(_ action: MacTaskAction, arguments: [String], home: String) {
        guard action.project, let raw = arguments.first, Self.validDirectory(home) else { return nil }
        let absolute = raw.hasPrefix("/") ? raw : (raw == "." ? home : (home == "/" ? "" : home) + "/" + raw)
        guard Self.validDirectory(absolute),
            Self.allowedPath(absolute)
        else { return nil }
        var relative = arguments
        if absolute == "/" || raw == "." {
            directory = absolute
            relative[0] = "."
        } else {
            directory = (absolute as NSString).deletingLastPathComponent
            relative[0] = (absolute as NSString).lastPathComponent
        }
        guard let parsed = MacProjectFiles(action, arguments: relative, account: true) else { return nil }
        self.arguments = relative
        file = parsed
    }

    static func run(action: String, arguments: [String], directory: String) throws -> String {
        guard let kind = MacTaskAction(rawValue: action), kind.project,
            validDirectory(directory), let leaf = arguments.first, !leaf.contains("/"),
            let item = MacAccountFile(kind, arguments: arguments, home: directory),
            let path = MacCommand.realPath(item.directory), allowedPath(path)
        else { throw MacTaskAction.Failure.unavailable }
        return try item.file.run(in: URL(fileURLWithPath: path, isDirectory: true))
    }
}
