import Foundation
import HermesKit

/// One kind of tool a turn used, in words, for the Simple view: "Searched the web", and how often.
/// It reads a step's name and state, and which of a fixed list of things a Mac app call did. Anything else
/// a tool was given and what came of it can hold paths, commands and secrets, so those stay in the
/// Advanced view. The web's `usedTools.ts` says the same.
struct UsedTool: Equatable, Identifiable {
    /// One thing a service or an app on the Mac was asked to do: "Search site catalog".
    struct Action: Equatable, Identifiable {
        let label: String
        var count = 0
        var failed = 0
        /// Its place in the list: a Mac can be asked the same thing again after another.
        var place = 0

        var id: String { "\(place)-\(label)" }
        /// It reads the same whether it worked or not, so it always says when it didn't.
        var note: String? {
            guard failed == count else { return UsedTool.note(count: count, failed: failed) }
            return count == 1
                ? String(localized: "didn’t work") : String(localized: "tried \(count) times, none worked")
        }
    }

    /// What it did, or that it couldn't when no call worked.
    let label: String
    let symbol: String
    /// A service's tools are one kind; this is what it was asked to do.
    let actions: [Action]
    let count: Int
    let failed: Int
    /// The same however its calls go, while `label` changes when none of them worked.
    let id: String
    /// What it's doing, while a call runs: "Searching the web".
    var doing: String? = nil
    /// Its calls together. `nil` when nobody timed one of them.
    var seconds: TimeInterval? = nil
    /// How far it has got, when it counts: "2 of 5 done", or "40%".
    var progress: String? = nil

    enum State: Equatable {
        case running, done, failed
        /// Some calls worked.
        case mixed
        /// It ended, and nothing here says how: history leaves out which calls failed.
        case ended
    }

    var state: State {
        if doing != nil { return .running }
        if failed > 0 { return failed == count ? .failed : .mixed }
        return seconds == nil ? .ended : .done
    }

    /// Quieter, after its name: how far it has got, or how often it was used and what didn't work.
    /// What a service was asked to do says how each went.
    var detail: String? {
        let often = actions.isEmpty ? Self.note(count: count, failed: failed) : nil
        guard let progress else { return often }
        return failed > 0 ? [often, progress].compactMap(\.self).joined(separator: " · ") : progress
    }

    /// After a label that says "Couldn’t …" itself when no call worked.
    static func note(count: Int, failed: Int) -> String? {
        if count == 1 { return nil }
        if failed == count { return String(localized: "tried \(count) times") }
        return failed > 0
            ? String(localized: "\(failed) of \(count) didn’t work") : String(localized: "\(count) times")
    }

    /// Each kind once, in the order they were first used. The Mac's app and window calls are one kind,
    /// whose actions stay in the order they came: opening an app, reading its window and pressing a key
    /// make sense only as a sequence. Without reasoning that comes as a tool
    /// call, and without the search for a tool once one was used. `watched` is what this device saw
    /// of the turn, which history loaded since doesn't say.
    static func all(
        in steps: [ToolStep], watched: [ReplyTime.Step] = [], todos: ToolCount? = nil, helpers: ToolCount? = nil
    ) -> [UsedTool] {
        let seen = Dictionary(watched.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        struct Calls {
            let name: ToolName
            var actions: [Action] = []
            var count = 0
            var failed = 0
            var running: ToolStep?
            var seconds: TimeInterval? = 0
        }
        let named = steps.filter { !isReasoning($0.name) }.map { (name: ToolName($0), step: $0) }
        let used = named.filter { !$0.name.isDiscovery }
        var kinds: [Calls] = []
        for (name, step) in (used.isEmpty ? named : used) {
            let failed = step.state == .failed || (step.state == .done && seen[step.id]?.failed == true)
            let index = kinds.firstIndex { $0.name.kind == name.kind } ?? kinds.endIndex
            if index == kinds.endIndex { kinds.append(Calls(name: name)) }
            kinds[index].count += 1
            if failed { kinds[index].failed += 1 }
            if step.state == .running {
                kinds[index].running = step
            } else if let seconds = step.duration ?? seen[step.id]?.seconds {
                kinds[index].seconds? += seconds
            } else {
                kinds[index].seconds = nil
            }
            guard let action = name.action else { continue }
            let actions = kinds[index].actions
            let before = step.isMacAppCall ? actions.suffix(1) : actions[...]
            let asked = before.firstIndex { $0.label == action } ?? actions.endIndex
            if asked == actions.endIndex { kinds[index].actions.append(Action(label: action, place: asked)) }
            kinds[index].actions[asked].count += 1
            if failed { kinds[index].actions[asked].failed += 1 }
        }
        return kinds.map { kind in
            let none = kind.failed == kind.count
            // A sequence that says nothing is one plain row.
            let actions = kind.actions.allSatisfy { $0.label == ToolName.otherMacAction } ? [] : kind.actions
            // Looking for tools is one thing, however many looks it took.
            let once = kind.name.isDiscovery
            return UsedTool(
                label: none && actions.isEmpty ? kind.name.couldNot : kind.name.did, symbol: kind.name.symbol,
                actions: actions, count: once ? 1 : kind.count, failed: once ? (none ? 1 : 0) : kind.failed,
                id: kind.name.did, doing: kind.running.map { kind.name.doing ?? wordsWhileRunning($0.name) },
                seconds: kind.seconds,
                progress: kind.name.counts(todos: todos, helpers: helpers) ?? kind.running.flatMap { percent(of: $0) })
        }
    }

    static func wordsWhileRunning(_ tool: String) -> String {
        SessionProgress(text: SessionProgress.words(for: tool)).stem
    }

    /// A tool can say anything as its progress. Only a bare percentage is sure to give nothing away.
    static func percent(of step: ToolStep) -> String? {
        guard let progress = step.progress, progress.hasSuffix("%") else { return nil }
        let digits = progress.dropLast()
        return (1...3).contains(digits.count) && digits.allSatisfy { "0"..."9" ~= $0 } ? progress : nil
    }

    static func isReasoning(_ tool: String) -> Bool {
        ["think", "thinking", "reason", "reasoning", "sequentialthinking", "sequential_thinking"]
            .contains(tool.lowercased())
    }
}

/// How many of a turn's to-dos or helpers are done.
struct ToolCount: Equatable {
    let done: Int
    let total: Int

    /// `nil` with none to count.
    init?(done: Int, total: Int) {
        guard total > 0 else { return nil }
        self.done = done
        self.total = total
    }
}

/// A tool in words. The first words say what was tried, not that it came off: "Worked on files", not
/// "Edited files". Hermes's history leaves out which calls failed, so in a chat loaded afresh a failed
/// one looks done.
struct ToolName {
    let did: String
    let couldNot: String
    let symbol: String
    var action: String? = nil
    var isDiscovery = false
    /// While it runs. `nil` for the common kinds, which `SessionProgress.words` names.
    var doing: String? = nil
    private let tool: String
    /// Calls of one kind share a row.
    var kind: String { tool == "mac_app" || tool == "mac_window" ? Self.macAppKind : did }
    static let macAppKind = "mac app"

    /// A Mac app call that doesn't say what it did, among others that do.
    static let otherMacAction = String(localized: "Another action")

    init(_ step: ToolStep) {
        self.init(step.name)
        if step.isMacAppCall { action = step.operation.map(Self.words) ?? Self.otherMacAction }
    }

    /// Only the numbers: what's on the list and what a helper was asked stay in the Advanced view.
    func counts(todos: ToolCount?, helpers: ToolCount?) -> String? {
        switch tool {
        case "todo", "todo_list": todos.map { String(localized: "\($0.done) of \($0.total) done") }
        case "delegate_task": helpers.map { String(localized: "\($0.done) of \($0.total) finished") }
        default: nil
        }
    }

    private init(_ tool: String) {
        self.tool = tool
        if let known = Self.known(tool) {
            (did, couldNot, symbol) = known
            isDiscovery = tool == "tool_search" || tool == "tool_describe"
            // Which one is in what it was given. Without this, the list would only say its line again.
            if tool == "tool_call" { action = String(localized: "Which one isn’t shown") }
            return
        }
        let plain =
            tool.count <= 96
            && tool.unicodeScalars.allSatisfy {
                $0.isASCII && ($0.properties.isAlphabetic || $0 == "_" || $0 == "-" || ("0"..."9").contains($0))
            }
        // An MCP server's tool, as Hermes names it: the server, then what the tool does.
        if plain, tool.lowercased().hasPrefix("mcp__") {
            let rest = tool.dropFirst(5)
            if let split = rest.range(of: "__") {
                let service = Self.words(rest[..<split.lowerBound])
                var does = Self.words(rest[split.upperBound...])
                if !service.isEmpty {
                    // Many servers say their own name again in each tool's.
                    if does.count > service.count, does.starts(with: service) { does.removeFirst(service.count) }
                    let title = service.map(Self.capitalized).joined(separator: " ")
                    let asked = does.joined(separator: " ")
                    did = String(localized: "Used \(title)")
                    couldNot = String(localized: "Couldn’t use \(title)")
                    doing = String(localized: "Using \(title)")
                    symbol = Self.plug
                    action = asked.isEmpty ? nil : Self.capitalized(asked)
                    return
                }
            }
        }
        let isServer = tool.lowercased().hasPrefix("mcp_")
        let does = plain ? Self.words(isServer ? tool.dropFirst(4) : tool[...]).joined(separator: " ") : ""
        symbol = isServer ? Self.plug : "wrench.and.screwdriver"
        if does.isEmpty {
            did = String(localized: "Used another tool")
            couldNot = String(localized: "Couldn’t use another tool")
            doing = String(localized: "Using another tool")
        } else {
            did = String(localized: "Used \(does)")
            couldNot = String(localized: "Couldn’t use \(does)")
            doing = String(localized: "Using \(does)")
        }
    }

    private static let plug = "powerplug"
    private static let mac = "desktopcomputer"

    /// What was asked, not that it came off: history leaves out which calls failed.
    private static func words(_ operation: MacOperation) -> String {
        switch operation {
        case .status: String(localized: "Check app")
        case .open: String(localized: "Open app")
        case .activate: String(localized: "Bring app forward")
        case .inspect: String(localized: "Read window")
        case .press: String(localized: "Press button")
        case .pressSequence: String(localized: "Press several buttons")
        case .setText: String(localized: "Fill in text")
        case .move: String(localized: "Move pointer")
        case .click: String(localized: "Click")
        case .doubleClick: String(localized: "Double-click")
        case .rightClick: String(localized: "Right-click")
        case .drag: String(localized: "Drag")
        case .scroll: String(localized: "Scroll")
        case .key: String(localized: "Press key")
        case .type: String(localized: "Type text")
        case .screenshot: String(localized: "Take screenshot")
        case .readScreen: String(localized: "Read text on screen")
        }
    }

    private static func capitalized(_ words: String) -> String {
        words.prefix(1).uppercased() + String(words.dropFirst())
    }

    /// `search_siteCatalog` as words, "search site catalog", without the parts that are an account's
    /// or a connection's ID, or a key.
    private static func words(_ name: Substring) -> [String] {
        name.split { $0 == "_" || $0 == "-" }.filter { !looksLikeID($0) }.flatMap { part -> [String] in
            var spaced = ""
            var last: Character?
            for character in part {
                if character.isUppercase, let last, last.isLowercase || last.isNumber { spaced.append(" ") }
                spaced.append(character)
                last = character
            }
            return spaced.lowercased().split(separator: " ").map(String.init)
        }
    }

    private static func looksLikeID(_ part: Substring) -> Bool {
        let hasDigits = part.contains(where: \.isNumber)
        return part.count > 24 || (part.count >= 6 && part.allSatisfy(\.isNumber))
            || (part.count >= 8 && hasDigits && part.contains(where: \.isLetter))
    }

    private static func known(_ tool: String) -> (String, String, String)? {
        switch tool {
        case "read_file": (String(localized: "Looked at files"), String(localized: "Couldn’t read files"), "doc.text")
        case "write_file", "patch":
            (String(localized: "Worked on files"), String(localized: "Couldn’t edit files"), "pencil")
        case "search_files":
            (String(localized: "Searched files"), String(localized: "Couldn’t search files"), "magnifyingglass")
        case "terminal": (String(localized: "Ran commands"), String(localized: "Couldn’t run commands"), "terminal")
        case "read_terminal":
            (String(localized: "Looked at the terminal"), String(localized: "Couldn’t read the terminal"), "terminal")
        case "close_terminal":
            (String(localized: "Used the terminal"), String(localized: "Couldn’t close the terminal"), "terminal")
        case "process_manage":
            (
                String(localized: "Managed a running command"),
                String(localized: "Couldn’t manage a running command"), "terminal"
            )
        case "execute_code": (String(localized: "Ran code"), String(localized: "Couldn’t run code"), "curlybraces")
        case "skill_view": (String(localized: "Used a skill"), String(localized: "Couldn’t use a skill"), "book")
        case "skills_list": (String(localized: "Checked skills"), String(localized: "Couldn’t check skills"), "book")
        case "skill_manage":
            (String(localized: "Worked on a skill"), String(localized: "Couldn’t update a skill"), "book")
        case "session_search":
            (
                String(localized: "Searched earlier chats"), String(localized: "Couldn’t search earlier chats"),
                "magnifyingglass"
            )
        case "web_search":
            (String(localized: "Searched the web"), String(localized: "Couldn’t search the web"), "globe")
        case "web_extract":
            (String(localized: "Looked at web pages"), String(localized: "Couldn’t read web pages"), "globe")
        case "x_search": (String(localized: "Searched X"), String(localized: "Couldn’t search X"), "globe")
        case "delegate_task":
            (String(localized: "Asked a helper"), String(localized: "Couldn’t ask a helper"), "person.2")
        case "memory", "hindsight_retain", "hindsight_recall":
            (String(localized: "Used memory"), String(localized: "Couldn’t use memory"), "brain")
        case "todo", "todo_list":
            (
                String(localized: "Kept a to-do list"), String(localized: "Couldn’t update its to-do list"),
                "checklist"
            )
        case "cronjob":
            (String(localized: "Worked on routines"), String(localized: "Couldn’t change routines"), "alarm")
        case "text_to_speech", "fish_speak":
            (String(localized: "Worked on audio"), String(localized: "Couldn’t make audio"), "waveform")
        case "vision_analyze":
            (String(localized: "Looked at an image"), String(localized: "Couldn’t look at an image"), "photo")
        case "image_generate":
            (String(localized: "Worked on an image"), String(localized: "Couldn’t make an image"), "photo")
        case "tool_search", "tool_describe":
            (String(localized: "Looked for tools"), String(localized: "Couldn’t look for tools"), "magnifyingglass")
        // Runs a tool that `tool_search` found. Which one is in what it was given, which isn't shown.
        case "tool_call":
            (String(localized: "Used a connected tool"), String(localized: "Couldn’t use a connected tool"), plug)
        case _ where tool.hasPrefix("browser_"):
            (String(localized: "Used the browser"), String(localized: "Couldn’t use the browser"), "globe")
        // Hermes Mobile's tools, answered by the iPhone (Phone access).
        case _ where tool.hasPrefix("mobile_"):
            (String(localized: "Used your iPhone"), String(localized: "Couldn’t use your iPhone"), "iphone")
        // The paired Mac's, in the web's words (`macActivity.ts`).
        case "mac_run":
            (String(localized: "Ran commands on Mac"), String(localized: "Couldn’t run commands on Mac"), mac)
        case "mac_read":
            (String(localized: "Read a file on Mac"), String(localized: "Couldn’t read a file on Mac"), mac)
        case "mac_write":
            (String(localized: "Wrote a file on Mac"), String(localized: "Couldn’t write a file on Mac"), mac)
        case "mac_list":
            (String(localized: "Listed files on Mac"), String(localized: "Couldn’t list files on Mac"), mac)
        case "mac_search":
            (String(localized: "Searched files on Mac"), String(localized: "Couldn’t search files on Mac"), mac)
        case "mac_share_image":
            (String(localized: "Shared a Mac image"), String(localized: "Couldn’t share the Mac image"), mac)
        case "mac_window":
            (String(localized: "Used a Mac window"), String(localized: "Couldn’t use a Mac window"), mac)
        case "mac_app":
            (String(localized: "Used an app on Mac"), String(localized: "Couldn’t access an app on Mac"), mac)
        case "request_mac_action":
            (String(localized: "Contacted your Mac"), String(localized: "Couldn’t contact your Mac"), mac)
        default: nil
        }
    }
}
