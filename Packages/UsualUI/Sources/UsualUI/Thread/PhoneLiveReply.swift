#if os(iOS)
    import HermesKit
    import SwiftUI

    /// A running turn on iPhone, under the newest message: what the Bot is doing, then its reply as
    /// it's written, where the finished one will be. The only view that hears each lot of words
    /// (`ReplyStream`).
    struct PhoneLiveReply: View {
        let thread: ChatThread
        let agentName: String
        let joinsAbove: Bool
        /// Not while a card waits for you: the Bot isn't doing anything then.
        let showsProgress: Bool
        @Environment(\.conversationSight) private var sight
        @Environment(\.linkStatus) private var linkStatus

        var body: some View {
            // Out of sight it isn't drawn for each lot. Shown again, it catches up.
            let _ = sight.isShown ? thread.streaming.revision : 0
            let parts = StreamedText.parts(of: thread.state.draft)
            // The mark stands where the finished reply's actions will, so the end moves nothing.
            VStack(alignment: .leading, spacing: 4) {
                if !parts.isEmpty {
                    // The parts stand as far apart as one message's blocks do (`MarkdownView`).
                    VStack(alignment: .leading, spacing: Theme.messageBlockSpacing) {
                        ForEach(parts) { StreamedPart(part: $0).equatable() }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(Text("\(agentName), still writing"))
                }
                if showsProgress { progress(isWriting: !parts.isEmpty) }
            }
            .padding(.top, joinsAbove ? 0 : Theme.turnSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The words are the finished message's own, in its place: a fade would show both.
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
        }

        private func progress(isWriting: Bool) -> some View {
            let progress = SessionProgress.now(
                in: thread.state, isWriting: isWriting, isStopping: thread.isStopping,
                isOffline: linkStatus.note(catchingUp: thread.isCatchingUp) != nil)
            return HStack(spacing: 10) {
                PhoneWorkingMark(isStill: progress.isStill)
                // The words coming in say it's writing.
                if !isWriting || progress.isUrgent || progress.symbol != nil {
                    PhoneProgressWords(progress: progress)
                }
            }
            .frame(minHeight: PhoneReplyBar.height)
        }
    }

    /// One stretch of an unfinished reply. Those before the last are done, so new words lay out only
    /// the paragraph they're in, however long the reply has grown.
    private struct StreamedPart: View, Equatable {
        let part: StreamedText.Part

        nonisolated static func == (left: Self, right: Self) -> Bool { left.part == right.part }

        var body: some View {
            let segments = ReplySegment.split(StreamedText.blocks(of: part))
            VStack(alignment: .leading, spacing: SplitReply.cardGap) {
                ForEach(segments.indices, id: \.self) { index in
                    switch segments[index] {
                    case .text(let run): AgentBubble { MarkdownView(blocks: run) }
                    case .table(let table): TableCard(table: table, found: nil, jumpsHere: false)
                    }
                }
            }
            .padding(.top, part.besideTable ? SplitReply.cardGap - Theme.messageBlockSpacing : 0)
        }
    }

    /// Who is at work: the chat's own Bot, by its own face (Io only for the main Bot without a picture),
    /// or for a session, which goes by its title, a dot of no one's.
    private struct PhoneWorkingMark: View {
        let isStill: Bool
        @Environment(\.chatContact) private var contact

        var body: some View {
            if let contact, contact.showsFace {
                AgentAvatar(contact: contact.with(activity: isStill ? .idle : .working), size: 24, showsStatus: false)
            } else {
                Circle()
                    .fill(isStill ? Theme.secondaryInk : Theme.primary)
                    .frame(width: 9, height: 9)
                    .background { if !isStill { WorkingPulse(color: Theme.primary) } }
                    .frame(width: 20, height: 24)
                    .accessibilityHidden(true)
            }
        }
    }

    /// What it's doing, at a pace you can read, with a light passing over the words.
    private struct PhoneProgressWords: View {
        let progress: SessionProgress
        @State private var kept: SessionProgress?
        @State private var changed = Date.distantPast
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private static let leastShown: TimeInterval = 0.6

        var body: some View {
            let shown = progress.isUrgent ? progress : kept ?? progress
            HStack(spacing: 6) {
                if let symbol = shown.symbol { Image(systemName: symbol).scaledFont(size: 13) }
                Text(verbatim: shown.text).scaledFont(size: 16, weight: .medium).lineLimit(1, accessibility: 3)
            }
            .foregroundStyle(Theme.secondaryInk)
            .modifier(PassingLight(moves: !shown.isStill))
            .id(shown)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: shown)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: shown.text))
            .task(id: progress) {
                guard kept != progress else { return }
                if kept != nil, !progress.isUrgent {
                    let left = Self.leastShown - Date.now.timeIntervalSince(changed)
                    if left > 0 { try? await Task.sleep(for: .seconds(left)) }
                    guard !Task.isCancelled else { return }
                }
                changed = .now
                kept = progress
            }
        }
    }

    /// A band of the full ink that crosses grey words, over and over. Core Animation runs it, as it
    /// does `WorkingPulse`: in SwiftUI it drew the chat's end again on every frame of a reply. None
    /// under Reduce Motion or out of sight.
    private struct PassingLight: ViewModifier {
        let moves: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.motionPaused) private var motionPaused
        @Environment(\.conversationSight) private var sight
        @Environment(\.scenePhase) private var scenePhase

        func body(content: Content) -> some View {
            content.overlay {
                if moves, !reduceMotion, !motionPaused, sight.isShown, scenePhase != .background {
                    LightBand(ink: Theme.ink)
                        .mask { content }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private struct LightBand: UIViewRepresentable {
        let ink: Color

        func makeUIView(context: Context) -> Band { Band() }

        func updateUIView(_ view: Band, context: Context) {
            let ink = UIColor(ink).resolvedColor(with: view.traitCollection)
            view.gradient.colors = [ink.withAlphaComponent(0).cgColor, ink.cgColor, ink.withAlphaComponent(0).cgColor]
        }

        final class Band: UIView {
            override class var layerClass: AnyClass { CAGradientLayer.self }
            var gradient: CAGradientLayer { layer as! CAGradientLayer }

            override init(frame: CGRect) {
                super.init(frame: frame)
                gradient.startPoint = CGPoint(x: 0, y: 0.5)
                gradient.endPoint = CGPoint(x: 1, y: 0.5)
                gradient.locations = [-0.6, -0.3, 0]
                let cross = CABasicAnimation(keyPath: "locations")
                cross.fromValue = [-0.6, -0.3, 0]
                cross.toValue = [1, 1.3, 1.6]
                cross.duration = 1.8
                cross.repeatCount = .infinity
                // Kept while the app is away, which would take it off for good.
                cross.isRemovedOnCompletion = false
                gradient.add(cross, forKey: "cross")
            }

            @available(*, unavailable) required init?(coder: NSCoder) { nil }
        }
    }

    /// A bare icon that gives under the finger.
    struct PhoneIconPress: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(isEnabled ? (configuration.isPressed ? 0.5 : 1) : 0.35)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.86 : 1)
                .animation(.spring(duration: 0.25, bounce: 0.3), value: configuration.isPressed)
        }
    }
#endif
