import Foundation
import HermesKit

/// One step of a turn in words, for iPhone's list (`ToolActivityList`): "Read window", and how it went.
/// Like `UsedTool`, never anything else a tool was given or gave back.
struct ToolStoryStep: Equatable, Identifiable {
    /// The same however its call goes.
    let id: String
    var title: String
    /// Quieter, after it: what a service was asked, how often, how far it has got.
    var note: String?
    /// Never `mixed`: a call that failed isn't joined with one that didn't.
    var state: UsedTool.State
    /// `nil` when nobody timed one of its calls.
    var seconds: TimeInterval?

    /// The same calls that `UsedTool.all` tells by kind, in the order they came. The same thing done
    /// again right after itself is one step with a count.
    static func all(
        in steps: [ToolStep], watched: [ReplyTime.Step] = [], todos: ToolCount? = nil, helpers: ToolCount? = nil
    ) -> [Self] {
        let seen = Dictionary(watched.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        // The place too, as some models number their calls afresh.
        let named = steps.enumerated().filter { !UsedTool.isReasoning($0.element.name) }
            .map { (id: "\($0.offset)-\($0.element.id)", name: ToolName($0.element), step: $0.element) }
        let used = named.filter { !$0.name.isDiscovery }
        var groups: [Group] = []
        for (id, name, step) in used.isEmpty ? named : used {
            let failed = step.state == .failed || (step.state == .done && seen[step.id]?.failed == true)
            let isSame = groups.last.map {
                $0.name.kind == name.kind && $0.name.action == name.action && $0.failed == failed
            }
            if isSame != true { groups.append(Group(id: id, name: name, failed: failed)) }
            groups[groups.count - 1].add(step, seconds: step.duration ?? seen[step.id]?.seconds)
        }
        // How far a list or the helpers have got goes with the last time they came up.
        let lastTodo = groups.lastIndex { $0.name.counts(todos: todos, helpers: nil) != nil }
        let lastHelper = groups.lastIndex { $0.name.counts(todos: nil, helpers: helpers) != nil }
        return groups.enumerated().map { index, group in
            let isLast = index == lastTodo || index == lastHelper
            return group.told(progress: isLast ? group.name.counts(todos: todos, helpers: helpers) : nil)
        }
    }

    private struct Group {
        let id: String
        let name: ToolName
        let failed: Bool
        var count = 0
        var running: ToolStep?
        var seconds: TimeInterval? = 0

        mutating func add(_ step: ToolStep, seconds took: TimeInterval?) {
            count += 1
            if step.state == .running {
                running = step
            } else if let took {
                seconds? += took
            } else {
                seconds = nil
            }
        }

        func told(progress: String?) -> ToolStoryStep {
            let doing = running.map { name.doing ?? UsedTool.wordsWhileRunning($0.name) }
            // What a Mac app call did says more than that it was one. A service keeps its name before it.
            let isMac = name.kind == ToolName.macAppKind
            let own = isMac && name.action != ToolName.otherMacAction ? name.action : nil
            let asked = isMac ? nil : name.action
            // "Couldn’t …" says itself that it didn't work.
            let saysFailed = failed && own == nil && asked == nil
            let often: String? =
                name.isDiscovery
                ? nil
                : failed && !saysFailed
                    ? UsedTool.Action(label: "", count: count, failed: count).note
                    : UsedTool.note(count: count, failed: failed ? count : 0)
            let note = [asked, often, progress ?? running.flatMap(UsedTool.percent)].compactMap(\.self)
            return ToolStoryStep(
                id: id, title: own ?? doing ?? (saysFailed ? name.couldNot : name.did),
                note: note.isEmpty ? nil : note.joined(separator: " · "),
                state: running != nil ? .running : failed ? .failed : seconds == nil ? .ended : .done,
                seconds: seconds)
        }
    }
}

/// How much of a long list shows: it opens at its newest steps, and the earlier ones are a tap away.
/// Settled as the list opens, so a step that comes later never takes one you're reading away.
struct ToolStoryFold: Equatable {
    /// How many of the first steps are out of sight.
    private(set) var hidden: Int
    /// It opened long enough to have a line for the earlier ones.
    let folds: Bool

    init(count: Int) {
        hidden = Self.earlier(of: count)
        folds = hidden > 0
    }

    mutating func toggle(count: Int) { hidden = hidden > 0 ? 0 : Self.earlier(of: count) }

    private static func earlier(of count: Int) -> Int { count > 8 ? count - 6 : 0 }
}
