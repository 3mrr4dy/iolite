import HermesKit
import SwiftUI

extension SessionProgress {
    /// What the capsule's face and light go by.
    enum Phase: Equatable { case thinking, acting, stopping, offline }

    var phase: Phase {
        if isStill { return .offline }
        if isUrgent { return .stopping }
        // Only a running tool or helper has an icon.
        return symbol == nil ? .thinking : .acting
    }

    /// iPhone: what a Bot's capsule says, or `nil` beside an answer being written, which shows for
    /// itself that the Bot is at work.
    static func capsule(
        in state: ThreadState, besideAnswer: Bool, isStopping: Bool, isOffline: Bool
    ) -> Self? {
        var progress = now(in: state, isWriting: false, isStopping: isStopping, isOffline: isOffline)
        if progress.isStill {
            // The name says the link is down. This says what that means for the reply.
            progress = Self(text: String(localized: "Waiting to reconnect…"), isUrgent: true, isStill: true)
        }
        return besideAnswer && progress.phase == .thinking ? nil : progress
    }
}

#if os(iOS)
    /// iPhone: what a Bot is doing while its reply runs, where the reply will be. Its face, a few words
    /// of the app's own and how long it has gone, with a thin light in its colour going round the edge.
    /// A tap opens the tools used so far inside the same surface (`ToolActivityList`): their names,
    /// never what they were given. The Mac's is `BotLiveRow`, and a session has no capsule.
    struct BotActivityCapsule: View {
        let contact: Contact
        let progress: SessionProgress
        let since: Date?
        /// `nil` with nothing to open: no tool yet, or the Advanced view, which lists the steps itself.
        let tools: ReplyTools?
        /// Opened by you: brought into sight if it opened under the message box (`FoldReveal`).
        @State private var revealing = false
        @Environment(\.foldReveal) private var foldReveal
        @Environment(\.openToolLists) private var lists
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.motionPaused) private var motionPaused
        @Environment(\.conversationSight) private var sight
        @Environment(\.dynamicTypeSize) private var typeSize

        /// Half its height with one line of words, so it's a capsule until it opens or wraps.
        private static let radius: CGFloat = 22
        private static let shape = RoundedRectangle(cornerRadius: radius, style: .circular)

        private var showsTools: Bool { tools.map { lists?.isOpen($0.id) == true } ?? false }

        var body: some View {
            SteadyPace(progress: progress) { shown in
                surface(shown)
                    // Here, not in the words: the surface grows and shrinks with them.
                    .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: shown)
                    // A tool that comes or changes while the list is open moves the rest aside.
                    .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: tools)
            }
            .revealsInConversation($revealing)
            .padding(.trailing, Theme.agentSideRoom)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private func surface(_ shown: SessionProgress) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                // Always a button, so the face isn't made again when the first tool gives it something to open.
                Button {
                    if let tools { lists?.toggle(tools.id) }
                } label: {
                    line(shown)
                }
                .buttonStyle(.clickable)
                .allowsHitTesting(tools != nil)
                .accessibilityLabel(Text(verbatim: "\(contact.name), \(progress.text)"))
                .accessibilityValue(
                    tools == nil ? Text(verbatim: "") : showsTools ? Text("Expanded") : Text("Collapsed")
                )
                .accessibilityHint(tools == nil ? Text(verbatim: "") : Text("Shows the tools used so far"))
                .accessibilityRemoveTraits(tools == nil ? .isButton : [])
                .accessibilityAddTraits(.updatesFrequently)
                if let tools {
                    ToolFold(isOpen: showsTools, opensWidth: true) {
                        ToolActivityList(tools: tools)
                            .padding(EdgeInsets(top: 4, leading: 13, bottom: 14, trailing: 16))
                    } opened: {
                        revealing = foldReveal != nil
                    }
                }
            }
            .background { BotBubble(shape: Self.shape) }
            .overlay { edge(shown.phase) }
            .testFrame("botLive")
        }

        private func line(_ shown: SessionProgress) -> some View {
            HStack(spacing: 9) {
                face(shown.phase)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    HStack(alignment: .lastTextBaseline, spacing: 2) {
                        ZStack(alignment: .leading) {
                            Text(verbatim: shown.stem)
                                .foregroundStyle(Theme.ink)
                                .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .id(shown.text)
                                .transition(
                                    .asymmetric(
                                        insertion: .offset(y: 6).combined(with: .opacity),
                                        removal: .offset(y: -6).combined(with: .opacity)))
                        }
                        // The words' own "…", which moves on through one phase into the next.
                        if shown.stem != shown.text {
                            WorkingDots(color: Theme.ink, moves: shown.phase == .thinking || shown.phase == .acting)
                                .alignmentGuide(.lastTextBaseline) { $0[.bottom] }
                        }
                    }
                    if let since, !shown.isStill {
                        SessionElapsed(since: since).foregroundStyle(Theme.secondaryInk)
                    }
                }
                .scaledFont(size: 15)
                if tools != nil {
                    Image(systemName: "chevron.down")
                        .scaledFont(size: 10, weight: .semibold)
                        .foregroundStyle(Theme.secondaryInk)
                        .rotationEffect(.degrees(showsTools ? 180 : 0))
                        .animation(reduceMotion ? nil : ToolFoldMotion.spring, value: showsTools)
                        .transition(.opacity)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 15)
            .padding(.vertical, 8)
            .frame(minHeight: Self.radius * 2)
            .contentShape(Rectangle())
        }

        /// It dips once as what it does changes, and never loops.
        private func face(_ phase: SessionProgress.Phase) -> some View {
            AgentAvatar(contact: contact.with(activity: .idle), size: 28, showsStatus: false)
                .environment(\.ioLook, look(phase))
                .keyframeAnimator(initialValue: Dip(), trigger: reduceMotion ? .thinking : phase) { face, dip in
                    face.scaleEffect(x: dip.width, y: dip.height, anchor: .bottom)
                } keyframes: { _ in
                    KeyframeTrack(\.width) {
                        CubicKeyframe(1.08, duration: 0.1)
                        SpringKeyframe(1, duration: 0.36, spring: .bouncy)
                    }
                    KeyframeTrack(\.height) {
                        CubicKeyframe(0.86, duration: 0.1)
                        SpringKeyframe(1, duration: 0.36, spring: .bouncy)
                    }
                }
        }

        private struct Dip {
            var width: CGFloat = 1
            var height: CGFloat = 1
        }

        private func look(_ phase: SessionProgress.Phase) -> IoMark.Look {
            switch phase {
            case .thinking: .thinking
            case .acting: .working
            case .stopping: .ready
            case .offline: .away
            }
        }

        /// The light goes round while the Bot works. With Reduce Motion the whole edge is faintly lit instead.
        @ViewBuilder private func edge(_ phase: SessionProgress.Phase) -> some View {
            let works = phase == .thinking || phase == .acting
            Group {
                if reduceMotion {
                    Self.shape.strokeBorder(light.opacity(works ? 0.5 : 0), lineWidth: 1)
                } else {
                    EdgeLight(color: light, radius: Self.radius, moves: works && !motionPaused && sight.isShown)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        /// The face's colour, a little nearer the ink so a pale one still shows.
        private var light: Color {
            if contact.isMainBot, contact.tint == nil { return Theme.accent }
            let style = AvatarStyle(seed: contact.botID, paletteCount: Theme.agentPalette.count)
            let own = contact.chosenGlyph.map { Color($0.body) } ?? contact.tintColor(style: style)
            return own.mix(with: Theme.ink, by: 0.25)
        }
    }

    /// Core Animation turns the light in the render server, so no view is drawn again for a frame.
    private struct EdgeLight: UIViewRepresentable {
        let color: Color
        let radius: CGFloat
        let moves: Bool

        func makeUIView(context: Context) -> EdgeLightView { EdgeLightView() }

        func updateUIView(_ view: EdgeLightView, context: Context) {
            view.show(color.resolve(in: context.environment).cgColor, radius: radius, moves: moves)
        }
    }

    final class EdgeLightView: UIView {
        /// Holds the turning light to the edge.
        private let ring = CALayer()
        private let rim = CAShapeLayer()
        private let beam = CAGradientLayer()
        private var radius: CGFloat = 0
        private var moves = false

        private static let angle = "transform.rotation.z"
        private static let period: CFTimeInterval = 2.4

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            rim.fillColor = nil
            rim.strokeColor = UIColor.black.cgColor
            rim.lineWidth = 1.5
            beam.type = .conic
            beam.startPoint = CGPoint(x: 0.5, y: 0.5)
            beam.endPoint = CGPoint(x: 0.5, y: 0)
            // A long tail and a short head.
            beam.locations = [0, 0.4, 0.93, 1]
            ring.opacity = 0
            ring.mask = rim
            ring.addSublayer(beam)
            layer.addSublayer(ring)
        }

        required init?(coder: NSCoder) { nil }

        func show(_ color: CGColor, radius: CGFloat, moves: Bool) {
            let clear = color.copy(alpha: 0) ?? UIColor.clear.cgColor
            withoutActions { beam.colors = [clear, clear, color, clear] }
            if self.radius != radius {
                self.radius = radius
                setNeedsLayout()
            }
            guard self.moves != moves else { return }
            self.moves = moves
            if moves { turn() } else { rest() }
            // Fades in and out where it is.
            ring.opacity = moves ? 1 : 0
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard !bounds.isEmpty else { return }
            withoutActions {
                ring.frame = bounds
                rim.frame = bounds
                rim.contentsScale = traitCollection.displayScale
                let inside = bounds.insetBy(dx: rim.lineWidth / 2, dy: rim.lineWidth / 2)
                let corner = max(0, min(radius - rim.lineWidth / 2, inside.width / 2, inside.height / 2))
                rim.path = CGPath(roundedRect: inside, cornerWidth: corner, cornerHeight: corner, transform: nil)
                // Covers the corners at every angle.
                let side = hypot(bounds.width, bounds.height)
                beam.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                beam.position = CGPoint(x: bounds.midX, y: bounds.midY)
            }
        }

        /// A layer that leaves its window drops its animations.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, moves { turn() }
        }

        private func turn() {
            let from = (beam.value(forKeyPath: Self.angle) as? NSNumber)?.doubleValue ?? 0
            let turning = CABasicAnimation(keyPath: Self.angle)
            turning.fromValue = from
            turning.toValue = from + 2 * Double.pi
            turning.duration = Self.period
            turning.repeatCount = .infinity
            // Kept while the app is in the background.
            turning.isRemovedOnCompletion = false
            beam.add(turning, forKey: "turn")
        }

        /// Stops where it's seen, and costs nothing from then on.
        private func rest() {
            let angle = beam.presentation()?.value(forKeyPath: Self.angle)
            withoutActions {
                if let angle { beam.setValue(angle, forKeyPath: Self.angle) }
                beam.removeAnimation(forKey: "turn")
            }
        }

        private func withoutActions(_ change: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            change()
            CATransaction.commit()
        }
    }
#endif
