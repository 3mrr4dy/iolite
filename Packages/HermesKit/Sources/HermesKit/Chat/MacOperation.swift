import Foundation

/// What kind of thing a paired Mac's app or window call did. Only these exact names are kept: the rest
/// of a call's arguments can hold typed text, window titles and paths, and a step is saved on the
/// device. The web's `macOperation.ts` has the same list.
public enum MacOperation: String, Equatable, Sendable, Codable {
    case status, open, activate
    case inspect, press, move, click, drag, scroll, key, type, screenshot
    case pressSequence = "press_sequence"
    case setText = "set_text"
    case doubleClick = "double_click"
    case rightClick = "right_click"
    case readScreen = "read_screen"

    /// The tool that can be asked for it.
    fileprivate var tool: String {
        switch self {
        case .status, .open, .activate: "mac_app"
        default: "mac_window"
        }
    }
}

extension ToolStep {
    /// The paired Mac's app and window calls, which make sense only as one sequence.
    public var isMacAppCall: Bool { name == "mac_app" || name == "mac_window" }

    private static let macTools: Set<String> = [
        "mac_run", "mac_read", "mac_write", "mac_list", "mac_search", "mac_app", "mac_window", "mac_share_image",
        "request_mac_action",
    ]

    /// Names a Mac call that Hermes wrapped as `tool_call`, `{"calls": [{"name", "arguments"}]}`, and
    /// reads what kind of thing it did. A batch says nothing about one step, and another service's
    /// tool stays unnamed. `labels` name the calls when a history row has no arguments. What's already
    /// known stays when `args` doesn't say: a call's end may leave them out.
    mutating func readMacCall(args: JSONValue?, labels: JSONValue? = nil) {
        let calls = args?["calls"]?.phoneItems
        if name == "tool_call" {
            let named = calls?.isEmpty == false ? calls : labels?.phoneItems
            guard let named, named.count == 1, let inner = named[0]["name"]?.stringValue, Self.macTools.contains(inner)
            else { return }
            name = inner
        }
        guard isMacAppCall else { return }
        var given = args
        if args?["calls"] != nil {
            guard let calls, calls.count == 1, calls[0]["name"]?.stringValue == name else { return }
            given = calls[0]["arguments"]?.unwrappingObjectString
        }
        guard let asked = given?["operation"]?.stringValue.flatMap(MacOperation.init(rawValue:)), asked.tool == name
        else { return }
        operation = asked
    }
}
