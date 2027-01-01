import Foundation
import Testing

@testable import HermesKit

/// Several accounts of one MCP server: entries with the same address and names of their own.
@MainActor
struct MCPAccountsTests {
    private let mail = MCPServer(name: "mail-work", url: "https://mcp.example.com/mcp", auth: "header")

    private func list(_ servers: [MCPServer], auth: AuthSession? = nil) -> MCPServerList {
        let list = MCPServerList(profile: "ops", auth: { auth })
        list.servers = servers
        return list
    }

    @Test func refusesANameWhoseTokenHermesWouldSaveOverAnothers() {
        let apps = list([mail])
        for name in ["mail-work", "mail_work", "Mail Work", " mail.work "] {
            #expect(apps.nameProblem(name) != nil, "\(name)")
        }
        #expect(apps.nameProblem("mail-home") == nil && apps.nameProblem(" ") == nil)
        // Names without English letters all share one.
        #expect(list([MCPServer(name: "بريد")]).nameProblem("شغل")?.contains("بريد") == true)
    }

    /// The clash can come from an app added on another device since this list was read.
    @Test func neverSendsSuchAnAdd() async {
        let http = ScriptedHTTP { _ in
            (200, #"{"servers":[{"name":"mail-work","url":"https://mcp.example.com/mcp","auth":"header"}]}"#)
        }
        let auth = AuthSession(
            gateway: testGateway,
            tokens: TokenSet(
                accessToken: "a0", refreshToken: "r0", expiresAt: .now.addingTimeInterval(3600), provider: "nous",
                userID: "u1"),
            store: MemoryTokenStore(), http: http)
        let apps = list([], auth: auth)
        var draft = MCPServerDraft()
        draft.name = "Mail_Work"
        draft.url = "https://mcp.example.com/mcp"
        draft.auth = .token
        draft.token = "secret"
        #expect(await !apps.add(draft, allowingUnencrypted: true))
        #expect(await !apps.install(MCPCatalogEntry(name: "mail_work", description: ""), values: [:]))
        #expect(!http.requests.contains { $0.httpMethod == "POST" })
        #expect(apps.problem?.contains("mail-work") == true)
    }

    @Test func findsTheOtherAccountsByAddressWhateverKeyItCarries() {
        let other = MCPServer(name: "mail-home", url: "https://MCP.example.com:443/mcp/?key=2")
        let odd = MCPServer(name: "odd")
        let apps = list([
            mail, other, MCPServer(name: "docs", url: "https://docs.example.com/mcp"), odd, MCPServer(name: "odd2"),
        ])
        #expect(apps.otherAccounts(of: mail) == [other])
        #expect(apps.otherAccounts(of: odd).isEmpty)
        #expect(other.addressHoldsKey && !mail.addressHoldsKey)
    }

    @Test func theFormKeepsTheAddressAndAsksForTheTokenAgain() throws {
        var draft = try #require(MCPServerDraft(anotherAccountOf: mail))
        #expect(draft.name.isEmpty && draft.url == mail.url && draft.auth == .token && draft.token.isEmpty)
        draft.name = "mail-home"
        #expect(!draft.isComplete)
    }

    @Test func aProgramsKeysAreAskedForAgainAsSecrets() throws {
        let github = MCPServer(name: "github", command: "npx", args: ["-y", "a server"], envNames: ["TOKEN"])
        var draft = try #require(MCPServerDraft(anotherAccountOf: github))
        #expect(draft.kind == .program && draft.arguments == #"-y "a server""# && draft.env == ["TOKEN": ""])
        draft.name = "github-work"
        #expect(!draft.isComplete && !draft.hasSecret)
        draft.env["TOKEN"] = "new"
        #expect(draft.isComplete && draft.hasSecret && draft.secrets == ["new"])
        #expect(draft.body.args == github.args && draft.body.env == ["TOKEN": "new"])
    }

    @Test func isNotOfferedForWhatItCannotRepeat() {
        #expect(MCPServerDraft(anotherAccountOf: MCPServer(name: "browser", command: "x", plugin: "web")) == nil)
        #expect(MCPServerDraft(anotherAccountOf: MCPServer(name: "q", command: "x", args: [#"{"a": 1}"#])) == nil)
    }
}
