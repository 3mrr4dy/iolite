import Foundation
import Testing

@testable import HermesKit

@MainActor
struct ApprovalTests {
    private func request(_ params: JSONValue) -> JSONValue {
        ["id": "srq-1", "method": "approval", "params": params]
    }

    private let command: JSONValue = [
        "session_id": "live-1", "command": "git push -u origin main", "description": "Push to a remote",
        "choices": ["once", "session", "always", "deny"],
    ]

    private let folder: JSONValue = [
        "session_id": "live-1", "kind": "access", "path": "/home/hermes/site", "access": "read_write",
        "risk": "It could change any file here.", "choices": ["once", "always", "deny"],
    ]

    /// Opens a thread on the dashboard dialect with `open` waiting.
    private func openThread(waiting open: JSONValue) async throws -> (ChatThread, ScriptedGateway) {
        let gateway = ScriptedGateway()
        let channel = JSONRPCChannel(socket: gateway.socket, heartbeatInterval: .noProbe, probeAfter: .noProbe)
        await channel.start()
        let thread = ChatThread(contactID: "hermes", channel: { channel })
        thread.open(knownID: "stored-1", dialect: .legacy)
        _ = try await gateway.answer(
            0, method: "session.resume",
            result: [
                "session_id": "live-1", "running": true, "messages": .array([]), "open_requests": .array([open]),
            ])
        try await waitUntilOnMain { thread.isAttached }
        return (thread, gateway)
    }

    @Test func aFolderCardReadsItsPath() throws {
        let approval = try #require(ApprovalPrompt(ServerRequest(id: "srq-1", method: "approval", params: folder)))
        #expect(approval.kind == .folder(readWrite: true))
        #expect(approval.command == "/home/hermes/site")
        #expect(approval.description == "It could change any file here.")
    }

    @Test func aCommandCardIsACommand() throws {
        let approval = try #require(ApprovalPrompt(ServerRequest(id: "srq-1", method: "approval", params: command)))
        #expect(approval.kind == .command)
    }

    private let app: JSONValue = [
        "session_id": "live-1", "command": "Bring “Helium” to the front\nnet.imput.helium",
        "description": "Click in the window\nOpen the settings page", "why": .string(ApprovalPrompt.foregroundWhy),
        "choices": ["once", "deny", "session", "always"],
    ]

    private func appWith(_ changes: [String: JSONValue]) throws -> ApprovalPrompt {
        guard case .object(let fields) = app else { throw CancellationError() }
        let params = JSONValue.object(fields.merging(changes) { $1 })
        return try #require(ApprovalPrompt(ServerRequest(id: "srq-1", method: "approval", params: params)))
    }

    @Test func anAppAskedToTheFrontIsReadAndNamedForTheTask() throws {
        let approval = try appWith([:])
        #expect(approval.kind == .app(bundle: "net.imput.helium"))
        #expect(approval.command == "Helium")
        #expect(approval.description == "Click in the window\nOpen the settings page")
        #expect(approval.choices == [.once, .deny, .session, .always])
        #expect(approval.waitingAsk(advanced: true) == "Wants to bring “Helium” to the front")
        let answered = AnsweredApproval(command: "Helium", choice: .session, subject: .init(approval.kind))
        #expect(answered.answer == "Allowed for the task")
    }

    @Test func aCommandCannotPassForAnApp() throws {
        let line = "Bring “Helium” to the front\nnet.imput.helium"
        let changes: [[String: JSONValue]] = [
            ["why": .null], ["why": .string("Manual approval: " + ApprovalPrompt.foregroundWhy)],
            ["command": .string(line + "\nrm -rf ~")], ["command": .string("rm -rf ~; " + line)],
            ["command": "Bring “Helium” to the front\nrm -rf ~"], ["command": "Bring “A” “B” to the front\nnet.id"],
            ["command": "Bring “A\u{202E}b” to the front\nnet.id"], ["kind": "schedule"], ["approval_kind": "schedule"],
        ]
        for change in changes {
            let approval = try appWith(change)
            #expect(approval.kind == .command)
            #expect(approval.command == change["command"]?.stringValue ?? line)
        }
    }

    @Test func anAppAllowedForTheTaskIsNotListedForTheChat() async throws {
        let (thread, _) = try await openThread(waiting: request(app))
        let approval = try #require(thread.approvals.first)
        thread.answer(approval, with: .session)
        #expect(thread.allowedInChat.isEmpty)
        #expect(thread.approvals.isEmpty)
    }

    @Test func allowingInThisChatIsShownUntilHiddenAndStaysListed() async throws {
        let (thread, _) = try await openThread(waiting: request(command))
        let approval = try #require(thread.approvals.first)
        thread.answer(approval, with: .session)
        #expect(thread.allowedInChat == ["git push -u origin main"])
        #expect(!thread.hidesAllowedLine)
        thread.hideAllowedInChat()
        #expect(thread.hidesAllowedLine)
        // Hiding the line doesn't take it off the list of what you allowed.
        #expect(thread.allowedInChat == ["git push -u origin main"])
    }

    @Test func allowingOnceShowsNoLine() async throws {
        let (thread, _) = try await openThread(waiting: request(command))
        thread.answer(try #require(thread.approvals.first), with: .once)
        #expect(thread.allowedInChat.isEmpty)
    }
}
