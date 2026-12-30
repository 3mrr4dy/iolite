import Foundation

/// The gateway asking whether the agent may run a dangerous command, or, in a sandbox, open a
/// folder or reach a site. Or a Bot using your Mac asking to bring an app to the front.
public struct ApprovalPrompt: Identifiable, Equatable, Sendable {
    public enum Choice: String, CaseIterable, Sendable, Codable {
        /// Run it this time.
        case once
        /// Allow commands like it for the rest of this chat.
        case session
        /// Allow commands like it from now on.
        case always
        case deny
    }

    /// What's asked for (`kind` in Hermes's `ApprovalRequestParams`, v0.23.4).
    public enum Kind: Equatable, Sendable {
        case command
        /// A folder in the sandbox: `readWrite` to change files too.
        case folder(readWrite: Bool)
        case site
        /// An app on the paired Mac, by its bundle identifier.
        case app(bundle: String)
    }

    /// What the Mac tools send as `why`, word for word. Hermes's contracts have no kind for an app,
    /// and it writes a command's `why` itself, so no command can carry this.
    static let foregroundWhy =
        "Mac foreground access. Session covers this task only. Always covers this app on the paired Mac."

    /// The app a request asks to bring to the front, or `nil` for any other request. Everything has
    /// to match, and the card shows each part, so a request it isn't sure of stays a command with
    /// its full text.
    private static func foreground(_ params: JSONValue) -> (name: String, bundle: String)? {
        let kind = params["kind"]?.stringValue ?? params["approval_kind"]?.stringValue ?? "command"
        guard params["why"]?.stringValue == foregroundWhy, kind == "command",
            let command = params["command"]?.stringValue,
            let match = command.wholeMatch(
                of: /Bring “([^“”\p{C}\p{Zl}\p{Zp}]{1,96})” to the front\n([A-Za-z0-9][A-Za-z0-9.\-]{2,154})/)
        else { return nil }
        return (String(match.1), String(match.2))
    }

    /// It asks to bring an app to the front. The paired Mac keeps those allows, not Hermes.
    public var isApp: Bool {
        if case .app = kind { true } else { false }
    }

    /// The server request ID the answer goes back to.
    public let id: String
    public let sessionID: String
    /// Redacted by the gateway before it is sent. For a folder or site, its path or host; for
    /// an app, its name.
    public let command: String
    /// For an app, what the Bot will do there, then why.
    public let description: String
    /// What the gateway offers, in its order. `deny` is always possible.
    public let choices: [Choice]
    public let kind: Kind

    init(
        id: String, sessionID: String, command: String, description: String, choices: [Choice],
        kind: Kind = .command
    ) {
        self.id = id
        self.sessionID = sessionID
        self.command = command
        self.description = description
        self.choices = choices.contains(.deny) ? choices : choices + [.deny]
        self.kind = kind
    }

    init?(_ request: ServerRequest) {
        guard request.method == "approval", let sessionID = request.sessionID else { return nil }
        id = request.id
        self.sessionID = sessionID
        let params = request.params
        switch params["kind"]?.stringValue {
        case "access":
            kind = .folder(readWrite: params["access"]?.stringValue == "read_write")
            command = params["path"]?.stringValue ?? params["command"]?.stringValue ?? ""
        case "network":
            kind = .site
            command =
                params["label"]?.stringValue ?? params["host"]?.stringValue ?? params["command"]?.stringValue ?? ""
        default:
            if let app = Self.foreground(params) {
                kind = .app(bundle: app.bundle)
                command = app.name
            } else {
                kind = .command
                command = params["command"]?.stringValue ?? ""
            }
        }
        // A folder or site card's one line of risk stands where a command's description does.
        description = params["description"]?.stringValue?.nonBlank ?? params["risk"]?.stringValue ?? ""
        var choices: [Choice] = []
        if case .array(let offered) = params["choices"] {
            choices = offered.compactMap { $0.stringValue.flatMap(Choice.init(rawValue:)) }
        }
        if choices.isEmpty { choices = [.once] }
        if !choices.contains(.deny) { choices.append(.deny) }
        self.choices = choices
    }
}
