import Foundation

// Several accounts of one MCP server. Hermes has no accounts there: each is an entry of its own with
// the same address, and its name is what tells it apart, to the Bot as to you.

extension MCPServer {
    /// What Hermes files a server's token under (`_env_key_for_server` in `hermes_cli/mcp_config.py`).
    /// `mail-work` and `Mail work` share one, so adding the second would overwrite the first's token.
    static func credentialKey(_ name: String) -> String {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().unicodeScalars.map {
            switch $0 {
            case "A"..."Z", "0"..."9": Character($0)
            default: Character("_")
            }
        }
        return String(key).trimmingCharacters(in: ["_"])
    }

    /// What its entries have in common: the address without what may be a key, or the program and
    /// all it's started with.
    private var source: [String]? {
        guard let url else { return command.map { [$0] + args } }
        guard let parts = URLComponents(string: url), let host = parts.host else { return [url] }
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        let scheme = parts.scheme?.lowercased() ?? ""
        let port = parts.port ?? (scheme == "https" ? 443 : 80)
        return [scheme, host.lowercased(), String(port), path]
    }

    fileprivate func isAccount(of other: MCPServer) -> Bool {
        name != other.name && source != nil && source == other.source
    }

    /// Its address carries something of this account's: a query or a password, which may be its key.
    public var addressHoldsKey: Bool {
        guard let parts = url.flatMap(URLComponents.init(string:)) else { return false }
        return parts.query?.isEmpty == false || parts.user != nil || parts.password != nil
    }
}

extension MCPServerList {
    /// Why a new server can't be called `name`; `nil` when it can, or nothing's typed.
    public func nameProblem(_ name: String) -> String? {
        guard let wanted = name.nonBlank else { return nil }
        if servers.contains(where: { $0.name == wanted }) {
            return String(localized: "“\(wanted)” is already here. Choose another name.")
        }
        let key = MCPServer.credentialKey(wanted)
        guard let clash = servers.first(where: { MCPServer.credentialKey($0.name) == key }) else { return nil }
        return String(
            localized:
                "Hermes would save its sign-in over the one of “\(clash.name)”. Choose a name with other English letters or numbers."
        )
    }

    /// The other entries of the same server: its other accounts.
    public func otherAccounts(of server: MCPServer) -> [MCPServer] { servers.filter { $0.isAccount(of: server) } }
}

extension MCPServerDraft {
    /// A form for another account of `server`, without its name, token or keys, which Hermes never
    /// sends back. `nil` when it can't be described here: a plugin's server, or arguments with
    /// quotes in them.
    public init?(anotherAccountOf server: MCPServer) {
        guard !server.isFromPlugin else { return nil }
        self.init()
        if let url = server.url {
            self.url = url
            auth = server.auth == "oauth" ? .signIn : server.auth == "header" ? .token : .none
            return
        }
        let text = server.args.map { $0.isEmpty || $0.contains(where: \.isWhitespace) ? "\"\($0)\"" : $0 }
            .joined(separator: " ")
        guard let command = server.command, Self.split(text) == server.args else { return nil }
        kind = .program
        self.command = command
        arguments = text
        env = Dictionary(uniqueKeysWithValues: server.envNames.map { ($0, "") })
    }
}
