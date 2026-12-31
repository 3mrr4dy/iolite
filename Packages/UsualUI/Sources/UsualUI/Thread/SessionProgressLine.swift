import Foundation
import HermesKit
import SwiftUI

/// What a running session is doing, in a few words of the app's own: nothing a tool was given, and
/// nothing the model, a tool or the gateway wrote.
struct SessionProgress: Hashable {
    let text: String
    /// The running tool's icon.
    var symbol: String? = nil
    /// Told at once: what you asked for, or that the link is down.
    var isUrgent = false
    /// Nothing more comes for now, so nothing moves.
    var isStill = false

    /// The words without their "…", where three moving dots stand for it.
    var stem: String { text.hasSuffix("…") ? String(text.dropLast()) : text }

    static var thinking: Self { Self(text: String(localized: "Thinking…")) }

    static func now(in state: ThreadState, isWriting: Bool, isStopping: Bool, isOffline: Bool) -> Self {
        if isOffline { return Self(text: String(localized: "Reconnecting…"), isUrgent: true, isStill: true) }
        if isStopping { return Self(text: String(localized: "Stopping…"), isUrgent: true) }
        // Hermes's own words for a wait can name a provider or a limit.
        if state.live.status != nil { return Self(text: String(localized: "Waiting for a response…")) }
        let steps = Self.steps(in: state)
        let running = steps.filter { $0.state == .running }
        if running.count > 1 {
            return Self(
                text: String(localized: "Running \(running.count) tools…"), symbol: "wrench.and.screwdriver")
        }
        if let step = running.first {
            return Self(text: words(for: step.name), symbol: UsedTool.all(in: [step]).first?.symbol)
        }
        if isWriting { return Self(text: String(localized: "Typing…")) }
        let helpers = state.live.helpers.count(where: \.isRunning)
        if helpers > 0 {
            return Self(
                text: helpers == 1
                    ? String(localized: "1 helper working…") : String(localized: "\(helpers) helpers working…"),
                symbol: "person.2")
        }
        return steps.isEmpty ? thinking : Self(text: String(localized: "Reviewing results…"))
    }

    /// The running turn's tools, whatever came between them.
    static func steps(in state: ThreadState) -> [ToolStep] {
        state.items[min(state.turnStart, state.items.count)...].flatMap { item -> [ToolStep] in
            if case .activity(let steps) = item.content { steps } else { [] }
        }
    }

    /// A tool outside the common kinds isn't named: its name can be a server's or an account's.
    static func words(for tool: String) -> String {
        switch tool {
        case "delegate_task": String(localized: "Asking a helper…")
        // ellipsis: tool in progress
        case "memory", "hindsight_retain", "hindsight_recall": String(localized: "Using memory…")
        case "todo", "todo_list": String(localized: "Planning…")
        case "vision_analyze": String(localized: "Looking at an image…")
        case "image_generate": String(localized: "Making an image…")
        case "text_to_speech", "fish_speak": String(localized: "Making audio…")
        case "tool_search", "tool_describe": String(localized: "Looking for tools…")
        case _ where tool.hasPrefix("mobile_"): String(localized: "Using your iPhone…")  // ellipsis: tool in progress
        // The paired Mac's, as the web names them (`macActivity.ts`).
        case "mac_run": String(localized: "Running a command on Mac…")
        case "mac_read": String(localized: "Reading a file on Mac…")
        case "mac_write": String(localized: "Writing a file on Mac…")
        case "mac_list": String(localized: "Listing files on Mac…")
        case "mac_search": String(localized: "Searching files on Mac…")
        case "mac_share_image": String(localized: "Sharing a Mac image…")
        case "mac_window": String(localized: "Working in a Mac window…")
        case "mac_app": String(localized: "Checking an app on Mac…")
        case "request_mac_action": String(localized: "Working with your Mac…")
        default:
            ActivitySummary.category(of: tool) == .other
                ? String(localized: "Using a tool…") : ActivitySummary.doing(tool) + "…"  // ellipsis: tool in progress
        }
    }
}

/// What a reply is doing, changing at a pace you can read: quick tools in a row would flicker, and
/// so would "Thinking…" between two of them.
struct SteadyPace<Content: View>: View {
    let progress: SessionProgress
    @ViewBuilder let content: (SessionProgress) -> Content
    @State private var kept: SessionProgress?
    @State private var changed = Date.distantPast

    var body: some View {
        content(progress.isUrgent ? progress : kept ?? progress)
            .task(id: progress) {
                guard kept != progress else { return }
                if kept != nil {
                    let wait = progress.wait(after: Date.now.timeIntervalSince(changed))
                    if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                    guard !Task.isCancelled else { return }
                }
                changed = .now
                kept = progress
            }
    }
}

extension SessionProgress {
    /// How much longer the words before these stay, having shown for `shown` seconds.
    func wait(after shown: TimeInterval) -> TimeInterval {
        guard !isUrgent else { return 0 }
        return max(0.45 - shown, self == .thinking ? 0.7 : 0)
    }
}

/// "· 25s", each second. Only this text is drawn again for it, and not while nobody sees it.
struct SessionElapsed: View {
    let since: Date
    /// `false` where nothing comes before it to part it from.
    var isParted = true
    @Environment(\.motionPaused) private var motionPaused
    @Environment(\.conversationSight) private var sight

    var body: some View {
        if motionPaused || !sight.isShown {
            label(at: .now)
        } else {
            TimelineView(.periodic(from: since, by: 1)) { label(at: $0.date) }
        }
    }

    @ViewBuilder private func label(at date: Date) -> some View {
        // A time starting at 0 reads as a stalled clock. A turn this short isn't timed after either.
        let seconds = date.timeIntervalSince(since)
        if seconds >= ReplyTime.shortestReply {
            Text(verbatim: (isParted ? "· " : "") + ReplyTimeWords.shown(seconds))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                // VoiceOver would say every second.
                .accessibilityHidden(true)
        }
    }
}

#if os(macOS)
    import AppKit

    /// What a session is doing while its turn runs, as on the web: where "Worked for 11s" stands once
    /// it's done (`SessionWorkLine`), so the one becomes the other in its place. It opens onto the
    /// tools used so far, in the same words as after.
    struct SessionProgressLine: View {
        let thread: ChatThread
        let isWriting: Bool
        /// The Advanced view lists the steps itself.
        let showsTools: Bool
        @Environment(\.linkStatus) private var linkStatus
        @Zoomed private var above: CGFloat = Theme.turnSpacing

        var body: some View {
            let state = thread.state
            let progress = SessionProgress.now(
                in: state, isWriting: isWriting, isStopping: thread.isStopping,
                isOffline: linkStatus.note(catchingUp: thread.isCatchingUp) != nil)
            let tools: ReplyTools? =
                showsTools
                ? nil
                : ReplyTools(
                    Array(state.items[min(state.turnStart, state.items.count)...]), time: nil, showsTools: false)
            FoldedRow(opens: tools != nil) {
                HStack(spacing: 8) {
                    SessionDots(moves: !progress.isStill, runs: progress.symbol != nil)
                    SteadyProgress(progress: progress)
                    if let since = state.replyBegan, !progress.isStill { SessionElapsed(since: since) }
                }
            } rows: {
                if let tools { ReplyToolsRows(tools: tools) }
            }
            .padding(.top, above)
            .testFrame("sessionProgress")
        }
    }

    /// The words, each fading where the next ones come.
    struct SteadyProgress: View {
        let progress: SessionProgress
        /// A Bot's face with three dots says it's thinking (`BotLiveRow`).
        var thinksInDots = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            SteadyPace(progress: progress) { shown in
                ZStack(alignment: .leading) {
                    HStack(spacing: 5) {
                        if thinksInDots, shown == .thinking {
                            ThinkingDots()
                        } else {
                            if let symbol = shown.symbol { Image(systemName: symbol).scaledFont(size: 11.5) }
                            Text(verbatim: shown.text).lineLimit(1)
                        }
                    }
                    .id(shown)
                    .transition(.opacity)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: shown)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: shown.text))
            }
        }
    }

    /// A session has no face: nine dots stand in for it. A light crosses them corner to corner while
    /// the model thinks, and runs along the rows while a tool works. Core Animation moves it, so no
    /// view is drawn again for a frame.
    private struct SessionDots: View {
        let moves: Bool
        let runs: Bool
        @Zoomed private var size: CGFloat = 14
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.motionPaused) private var motionPaused
        @Environment(\.conversationSight) private var sight

        var body: some View {
            let lit = moves && !reduceMotion && !motionPaused && sight.isShown
            DotsLayerView(motion: lit ? (runs ? .rows : .corner) : .still)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    private enum DotsMotion { case still, corner, rows }

    private struct DotsLayerView: NSViewRepresentable {
        let motion: DotsMotion

        func makeNSView(context: Context) -> DotsView { DotsView() }

        func updateNSView(_ view: DotsView, context: Context) { view.motion = motion }
    }

    private final class DotsView: NSView {
        private let dots = (0..<9).map { _ in CALayer() }
        var motion = DotsMotion.still {
            didSet { if motion != oldValue { light() } }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for dot in dots {
                dot.opacity = 0.4
                layer?.addSublayer(dot)
            }
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // 3 pt dots, 2.5 apart, in 14.
            let unit = bounds.width / 14
            for (index, dot) in dots.enumerated() {
                dot.frame = CGRect(
                    x: (0.5 + CGFloat(index % 3) * 5.5) * unit, y: (0.5 + CGFloat(index / 3) * 5.5) * unit,
                    width: 3 * unit, height: 3 * unit)
                dot.cornerRadius = 1.5 * unit
            }
            CATransaction.commit()
            paint()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            paint()
        }

        /// A layer that leaves its window drops its animations.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { light() }
        }

        // Clicks go to the line it's in.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func paint() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let ink = NSColor(Theme.ink).cgColor
                for dot in dots { dot.backgroundColor = ink }
            }
        }

        private func light() {
            let now = CACurrentMediaTime()
            for (index, dot) in dots.enumerated() {
                dot.removeAnimation(forKey: "light")
                guard motion != .still else { continue }
                let steps = motion == .rows ? index % 3 + index / 3 * 3 : index % 3 + index / 3
                let period = motion == .rows ? 1.17 : 1.5
                let light = CAKeyframeAnimation(keyPath: "opacity")
                light.values = [0.22, 0.95, 0.22, 0.22]
                light.keyTimes = [0, 0.22, 0.6, 1]
                light.timingFunctions = (0..<3).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
                light.duration = period
                light.beginTime = now + Double(steps) * 0.13 - period
                light.repeatCount = .infinity
                light.isRemovedOnCompletion = false
                dot.add(light, forKey: "light")
            }
        }
    }
#endif
