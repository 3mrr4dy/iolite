import AppKit
import ApplicationServices

/// Presses a short list of plain buttons by their exact labels, reading the window again
/// between presses. Nothing is retried. Only Accessibility presses are sent, so focus, the
/// pointer and the keyboard stay as they were.
struct MacPressSequence {
    typealias Failure = MacWindowActions.Failure

    /// What must stay the same about a button from the first reading to its last press.
    private struct Button: Equatable {
        let state: [String]
        let frame: CGRect
    }

    private static let settleLimit: Duration = .milliseconds(400)
    private static let timeLimit: Duration = .seconds(30)
    private static let windowButtons: Set = [
        kAXCloseButtonSubrole, kAXMinimizeButtonSubrole, kAXZoomButtonSubrole, "AXFullScreenButton",
    ]

    let app: String
    let labels: [String]
    let target: MacWindowActions.Target
    let shouldStop: () -> Bool

    static func valid(_ arguments: [String]) -> Bool {
        arguments.count == 4 && arguments[0] == "press_sequence"
            && (arguments[2] == "current" || MacWindowActions.matches(arguments[2], #"\Awin_[0-9a-f]{16}\z"#))
            && labels(in: arguments[3]) != nil
    }

    /// Labels are written as a reading shows them, without the quotes.
    static func labels(in json: String) -> [String]? {
        guard json.utf8.count <= MacWindowActions.textLimit,
            let labels = try? JSONDecoder().decode([String].self, from: Data(json.utf8)),
            (2...12).contains(labels.count),
            labels.allSatisfy({
                (1...200).contains($0.count) && MacWindowTree.plain($0) == $0 && !MacWindowPolicy.hidesText($0)
            })
        else { return nil }
        return labels
    }

    /// Throws only while nothing has been pressed. After that, the result says how far it got.
    func run(window reference: String) throws -> String {
        guard !labels.contains(where: { MacWindowPolicy.isPrivate($0, field: false) }) else { throw Failure.denied }
        guard target.eligible else { throw Failure.window }
        let end = ContinuousClock.now + Self.timeLimit
        var tree = try MacWindowTree(target: target)
        guard let first = WindowInput(target, tree.window) else { throw Failure.window }
        guard reference == "current" || reference == first.reference else { throw Failure.stale }
        var expected: [String: Button] = [:]
        for label in Set(labels) { expected[label] = try find(label, in: tree, window: first).button }

        var completed = 0
        var unchanged: [Int] = []
        var failure: Failure?
        do {
            for label in labels {
                guard ContinuousClock.now < end else { throw Failure.window }
                let (control, button) = try find(label, in: tree, window: first)
                guard button == expected[label] else { throw Failure.stale }
                // Reading takes a moment. Check again just before the press.
                guard target.eligible else { throw Failure.window }
                guard tree.isCurrent(control), WindowInput.frame(control.element) == button.frame,
                    WindowInput(target, tree.window)?.reference == first.reference
                else { throw Failure.stale }
                AXUIElementSetMessagingTimeout(control.element, 5)
                guard !shouldStop(),
                    AXUIElementPerformAction(control.element, kAXPressAction as CFString) == .success
                else { throw Failure.runFailed }
                completed += 1
                let before = tree.digest
                tree = try settle(after: tree, final: completed == labels.count)
                if tree.digest == before { unchanged.append(completed) }
            }
        } catch {
            failure = error as? Failure ?? .runFailed
        }

        // A failure may mean the window is no longer what `tree` holds.
        var last: MacWindowTree? = tree
        if failure != nil, !shouldStop() { last = target.eligible ? try? MacWindowTree(target: target) : nil }
        if last == nil || !target.eligible {
            last = nil
            failure = failure ?? .window
        }
        return try result(completed, unchanged, failure, last)
    }

    /// The only button with this label, in a window with nothing private in it: a keypad
    /// beside a passcode field must not be typed on.
    private func find(
        _ label: String, in tree: MacWindowTree, window: WindowInput
    ) throws -> (control: MacWindowTree.Control, button: Button) {
        guard tree.privateRects.isEmpty else { throw Failure.denied }
        let count = tree.pressLabels.filter { $0 == label }.count
        guard count > 0 else { throw Failure.stale }
        // A shortened reading can't show that a label is the only one.
        guard count == 1, !tree.limited else { throw Failure.invalid }
        guard let control = tree.controls.first(where: { $0.label == label && $0.state[0] == kAXButtonRole }),
            !Self.windowButtons.contains(control.state[1])
        else { throw Failure.invalid }
        guard let frame = WindowInput.frame(control.element), !frame.isEmpty,
            window.bounds.contains(CGPoint(x: frame.midX, y: frame.midY))
        else { throw Failure.stale }
        return (control, Button(state: control.state, frame: frame))
    }

    /// Revalidate once the UI changes. Only the final reading needs to settle.
    /// Report accepted presses with no visible effect separately. A window that never changes,
    /// or never stops changing, is used as it is after a short limit.
    private func settle(after old: MacWindowTree, final: Bool) throws -> MacWindowTree {
        let limit = ContinuousClock.now + Self.settleLimit
        var previous: MacWindowTree?
        while true {
            usleep(previous == nil ? 16_000 : 32_000)
            guard target.eligible else { throw Failure.window }
            let next = try? MacWindowTree(target: target)
            if let next, next.digest != old.digest, (!final || next.digest == previous?.digest) { return next }
            if shouldStop() || ContinuousClock.now >= limit {
                guard let next else { throw Failure.window }
                return next
            }
            previous = next
        }
    }

    /// Escaping makes the text longer, so shorten the reading until all of it fits.
    private func result(_ completed: Int, _ unchanged: [Int], _ failure: Failure?, _ tree: MacWindowTree?) throws -> String {
        var limit = MacWindowActions.outputLimit - 160
        while true {
            let inspection = tree.map { MacWindowActions.inspection(app, tree: $0, limit: limit) } ?? ""
            let data = try JSONSerialization.data(
                withJSONObject: [
                    "completed": completed, "unchanged_steps": unchanged,
                    "error": failure?.rawValue ?? NSNull(), "inspection": inspection,
                ] as [String: Any], options: [.sortedKeys, .withoutEscapingSlashes])
            let excess = data.count - MacWindowActions.outputLimit
            if excess <= 0 || limit == 0 { return String(decoding: data, as: UTF8.self) }
            limit = max(0, limit - excess)
        }
    }
}
