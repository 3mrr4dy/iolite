import Foundation
import Testing

@testable import HermesKit

/// A paired Mac's calls, as Hermes sends them live and as its history wraps them in `tool_call`.
struct MacOperationTests {
    private func call(_ name: String, _ arguments: JSONValue) -> JSONValue {
        ["name": .string(name), "arguments": arguments]
    }

    private func batch(_ calls: JSONValue...) -> JSONValue { ["calls": .array(calls)] }

    private func row(_ id: String, args: JSONValue) -> JSONValue {
        ["role": "tool", "name": "tool_call", "tool_call_id": .string(id), "args": args]
    }

    private func loaded(_ rows: JSONValue...) throws -> ThreadState {
        ThreadState(history: try JSONValue.array(rows).decode([HistoryMessage].self), running: false)
    }

    private func steps(_ state: ThreadState) -> [ToolStep] {
        state.items.flatMap { item -> [ToolStep] in
            if case .activity(let steps) = item.content { steps } else { [] }
        }
    }

    private func read(_ name: String, _ args: JSONValue?) -> ToolStep {
        var step = ToolStep(id: "a", name: name, context: "", state: .done)
        step.readMacCall(args: args)
        return step
    }

    @Test func historysWrappedCallsAreNamedInOrderAndKeepNothingElse() throws {
        let state = try loaded(
            row("a", args: batch(call("mac_app", ["operation": "activate", "app_name": "PRIVATE"]))),
            row("b", args: batch(call("mac_window", ["operation": "inspect", "window_title": "PRIVATE"]))),
            row("c", args: batch(call("mac_window", .string(#"{"operation": "key", "value": "PRIVATE"}"#)))),
            row("d", args: batch(call("mac_run", ["command": "PRIVATE"]))))
        #expect(steps(state).map(\.name) == ["mac_app", "mac_window", "mac_window", "mac_run"])
        #expect(steps(state).map(\.operation) == [.activate, .inspect, .key, nil])
        let saved = try JSONEncoder().encode(state)
        #expect(!String(decoding: saved, as: UTF8.self).contains("PRIVATE"))
        #expect(steps(try JSONDecoder().decode(ThreadState.self, from: saved)) == steps(state))
    }

    @Test func aRowWithoutArgumentsIsNamedByItsLabel() throws {
        let state = try loaded(["role": "tool", "name": "tool_call", "labels": [["name": "mac_read", "kind": "tool"]]])
        #expect(steps(state).map(\.name) == ["mac_read"])
    }

    @Test func aBatchAndAnUnknownToolStayGeneric() {
        let app = call("mac_app", ["operation": "open"])
        #expect(read("tool_call", batch(app, call("web_search", [:]))).name == "tool_call")
        #expect(read("tool_call", batch(call("mac_run /PRIVATE", [:]))).name == "tool_call")
        #expect(read("tool_call", batch(call("harbor_search", [:]))).name == "tool_call")
        #expect(read("tool_call", nil).name == "tool_call")
        #expect(read("terminal", batch(app)).name == "terminal")
    }

    @Test func onlyAToolsOwnKnownOperationsAreKept() {
        #expect(read("mac_window", ["operation": "press_sequence"]).operation == .pressSequence)
        #expect(read("mac_window", ["operation": "key /PRIVATE"]).operation == nil)
        #expect(read("mac_app", ["operation": "key"]).operation == nil)
        #expect(read("terminal", ["operation": "open"]).operation == nil)
        #expect(read("mac_app", batch(call("mac_window", ["operation": "open"]))).operation == nil)
        let open = call("mac_app", ["operation": "open"])
        #expect(read("mac_app", batch(open, open)).operation == nil)
    }

    @Test func aCallsEndAndAReloadThatLeaveTheOperationOutKeepIt() throws {
        func event(_ type: String, _ payload: JSONValue) -> GatewayEvent {
            GatewayEvent(type: type, sessionID: "s1", seq: nil, payload: payload)
        }
        var live = ThreadState(history: [HistoryMessage(role: "user", text: "Go")], running: false)
        live.apply(event("message.start", [:]))
        live.apply(
            event(
                "tool.start",
                ["tool_id": "a", "name": "tool_call", "args": batch(call("mac_app", ["operation": "open"]))]))
        live.apply(event("tool.complete", ["tool_id": "a", "name": "tool_call"]))
        live.apply(event("message.complete", ["text": "Done"]))
        #expect(steps(live).map(\.name) == ["mac_app"])
        #expect(steps(live).map(\.operation) == [.open])

        var reloaded = try loaded(
            ["role": "user", "text": "Go"],
            ["role": "tool", "name": "tool_call", "tool_call_id": "a", "labels": [["name": "mac_app"]]],
            ["role": "assistant", "text": "Done"])
        #expect(steps(reloaded).map(\.operation) == [nil])
        reloaded.keepLiveDetails(from: live)
        #expect(steps(reloaded).map(\.operation) == [.open])
    }
}
