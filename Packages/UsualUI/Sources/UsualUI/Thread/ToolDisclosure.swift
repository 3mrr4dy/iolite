#if os(iOS)
    import HermesKit
    import SwiftUI

    /// One quiet line for what a turn did, "Ran commands, searched the web +2", which opens in place onto
    /// the list (`ToolActivityList`). The same line and list under a Bot's reply and over a session's,
    /// while they run and after. The running Bot's capsule opens the same list inside itself.
    struct ToolDisclosure: View {
        let tools: ReplyTools
        /// Before the line: when the reply came.
        var time: String? = nil
        /// Instead of the tools' own summary.
        var words: (title: String, note: String?)? = nil
        var spoken: String? = nil
        /// A session's turn is running: its dot stands where the icon does.
        var isWorking = false
        @State private var revealing = false
        /// Outside a chat, which keeps them for all its lines.
        @State private var ownLists = OpenToolLists()
        @Environment(\.openToolLists) private var chatLists
        @Environment(\.foldReveal) private var foldReveal
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var lists: OpenToolLists { chatLists ?? ownLists }
        private var isOpen: Bool { lists.isOpen(tools.id) }

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    lists.toggle(tools.id)
                } label: {
                    line
                }
                .buttonStyle(.clickable)
                .accessibilityLabel(Text(verbatim: label))
                .accessibilityValue(isOpen ? Text("Expanded") : Text("Collapsed"))
                .accessibilityHint(Text("Shows the tools used"))
                ToolFold(isOpen: isOpen) {
                    ToolActivityList(tools: tools)
                        .padding(EdgeInsets(top: 2, leading: 0, bottom: 10, trailing: 4))
                } opened: {
                    revealing = foldReveal != nil
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(reduceMotion ? nil : ToolFoldMotion.spring, value: tools)
            .revealsInConversation($revealing)
            .testFrame("replyTools")
        }

        private var shown: (title: String, note: String?) { words ?? tools.summary }

        private var label: String {
            let words = spoken ?? [shown.title, shown.note].compactMap(\.self).joined(separator: ", ")
            return [time, isWorking ? String(localized: "Working") : nil, words].compactMap(\.self)
                .joined(separator: ", ")
        }

        private var line: some View {
            HStack(spacing: 6) {
                if let time { Text(verbatim: time).scaledFont(size: 11.5).monospacedDigit().fixedSize() }
                if isWorking {
                    SessionWorkingDot().padding(.trailing, 2)
                } else {
                    Image(systemName: tools.failed > 0 ? "exclamationmark.circle" : tools.symbols.first ?? "wrench")
                        .scaledFont(size: 12)
                        .foregroundStyle(tools.failed > 0 ? Theme.danger : Theme.secondaryInk)
                        .frame(minWidth: 18)
                }
                Text(verbatim: shown.title).lineLimit(1, accessibility: 3).multilineTextAlignment(.leading)
                // Short of room, the summary is cut and what didn't work still shows.
                if let note = shown.note {
                    Text(verbatim: "· " + note).lineLimit(1, accessibility: 2).layoutPriority(1)
                }
                Image(systemName: "chevron.down")
                    .scaledFont(size: 9.5, weight: .semibold)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(reduceMotion ? nil : ToolFoldMotion.spring, value: isOpen)
            }
            .scaledFont(size: 13)
            .monospacedDigit()
            .foregroundStyle(Theme.secondaryInk)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    enum ToolFoldMotion {
        /// Without a bounce: the messages below ride on it.
        static let spring = Animation.smooth(duration: 0.34)
    }

    /// What a line of tools opens, coming down from under it and fading as it does. Everything below
    /// follows on each frame. Closed, it isn't there at all. It's open from its first frame when the list
    /// was open before its line moved.
    struct ToolFold<Content: View>: View {
        let isOpen: Bool
        /// Its line is as narrow as its words, and the list isn't (`BotActivityCapsule`).
        var opensWidth = false
        let content: Content
        /// You opened it, and it has its whole height.
        let opened: () -> Void
        @State private var isMounted: Bool
        @State private var progress: CGFloat
        /// A close that ends after you opened it again leaves it up.
        @State private var changes = 0
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        init(
            isOpen: Bool, opensWidth: Bool = false, @ViewBuilder content: () -> Content,
            opened: @escaping () -> Void
        ) {
            self.isOpen = isOpen
            self.opensWidth = opensWidth
            self.content = content()
            self.opened = opened
            _isMounted = State(initialValue: isOpen)
            _progress = State(initialValue: isOpen ? 1 : 0)
        }

        var body: some View {
            // A stack, so there's always something to hear the change.
            VStack(spacing: 0) {
                if isOpen || isMounted {
                    content
                        .opacity(progress)
                        .modifier(FoldedHeight(progress: progress, opensWidth: opensWidth))
                        .allowsHitTesting(isOpen)
                        .accessibilityHidden(!isOpen)
                        // It has faded by then, or is meant to be there at once.
                        .transition(.identity)
                }
            }
            .onChange(of: isOpen) { _, open in move(open) }
        }

        private func move(_ open: Bool) {
            changes += 1
            let change = changes
            if open { isMounted = true }
            withAnimation(reduceMotion ? nil : ToolFoldMotion.spring, completionCriteria: .logicallyComplete) {
                progress = open ? 1 : 0
            } completion: {
                guard change == changes else { return }
                if open { opened() } else { isMounted = false }
            }
        }
    }

    /// What a turn did or is doing, step by step in the order it came, each after a small mark: what it was,
    /// how it went and how long it took. Never what a tool was given or gave back. The Advanced view lists
    /// every step.
    struct ToolActivityList: View {
        let tools: ReplyTools
        @State private var fold: ToolStoryFold
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        init(tools: ReplyTools) {
            self.tools = tools
            _fold = State(initialValue: ToolStoryFold(count: tools.story.count))
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                if tools.entries.isEmpty {
                    if fold.folds { earlier }
                    ForEach(tools.story.dropFirst(fold.hidden)) { ToolStoryRow(step: $0).transition(.opacity) }
                } else {
                    ReplyToolsRows(tools: tools)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Tools used for this reply"))
        }

        private var earlier: some View {
            let failed = tools.story.prefix(fold.hidden).contains { $0.state == .failed }
            return Button {
                withAnimation(reduceMotion ? nil : ToolFoldMotion.spring) { fold.toggle(count: tools.story.count) }
            } label: {
                HStack(spacing: 0) {
                    ToolStoryMark(state: failed ? .failed : nil)
                    HStack(spacing: 6) {
                        Text(fold.hidden > 0 ? "\(fold.hidden) earlier steps" : "Show fewer")
                        Image(systemName: "chevron.down")
                            .scaledFont(size: 9.5, weight: .semibold)
                            .rotationEffect(.degrees(fold.hidden > 0 ? 0 : 180))
                            .accessibilityHidden(true)
                    }
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.secondaryInk)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.clickable)
            .accessibilityValue(failed ? Text("Something didn’t work") : Text(verbatim: ""))
        }
    }

    /// Before each step: quiet once it's over, lit while it runs, amber when it didn't work.
    private struct ToolStoryMark: View {
        /// `nil` for no mark, with its room kept.
        let state: UsedTool.State?
        @ScaledSize(relativeTo: .subheadline) private var room: CGFloat = 18

        var body: some View {
            let isRunning = state == .running
            Circle()
                .fill(color)
                .frame(width: isRunning ? 6 : 4, height: isRunning ? 6 : 4)
                .background { if isRunning { Circle().fill(color.opacity(0.18)).padding(-3) } }
                .frame(width: 8)
                .frame(width: room, alignment: .leading)
                .accessibilityHidden(true)
        }

        private var color: Color {
            switch state {
            case nil: .clear
            case .running: Theme.accent
            case .failed, .mixed: Theme.needsYouInk
            case .done, .ended: Theme.ink.opacity(0.24)
            }
        }
    }

    /// The step it's on is in ink, with moving dots. The others are quiet.
    private struct ToolStoryRow: View {
        let step: ToolStoryStep

        private var isRunning: Bool { step.state == .running }

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                ToolStoryMark(state: step.state)
                    // Level with the middle of the first line's letters.
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                words
                Spacer(minLength: 10)
                if isRunning {
                    WorkingDots(color: Theme.secondaryInk, moves: true)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                        .accessibilityElement()
                        .accessibilityLabel(Text("Running"))
                } else if let seconds = step.seconds, seconds >= ReplyTime.shortestStep {
                    Text(verbatim: ReplyTimeWords.shown(seconds))
                        .scaledFont(size: 12)
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryInk)
                        .fixedSize()
                        .accessibilityLabel(Text(verbatim: ReplyTimeWords.spoken(seconds)))
                }
            }
            .scaledFont(size: 14)
            .accessibilityElement(children: .combine)
        }

        /// One text, so a long name keeps its note beside its last word.
        private var words: some View {
            let title = Text(verbatim: step.title).foregroundStyle(isRunning ? Theme.ink : Theme.secondaryInk)
            let note = Text(verbatim: step.note.map { " · " + $0 } ?? "")
                .foregroundStyle(step.state == .failed ? Theme.needsYouInk : Theme.secondaryInk)
            return Text("\(title)\(note)")
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
#endif
