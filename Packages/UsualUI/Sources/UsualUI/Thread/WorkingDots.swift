#if os(iOS)
    import SwiftUI

    /// Three small dots that rise and brighten one after the other: the "…" after what a Bot is doing,
    /// and the mark of a tool that runs. Core Animation moves them, so no view is drawn again for a
    /// frame. Standing still, under Reduce Motion or out of sight, they're a plain "…".
    struct WorkingDots: View {
        let color: Color
        let moves: Bool
        /// Larger and calmer, where they stand alone: they only brighten in turn (`BotActivityCapsule`).
        var isQuiet = false
        @ScaledSize(relativeTo: .subheadline) private var small: CGFloat = 2.5
        @ScaledSize(relativeTo: .subheadline) private var large: CGFloat = 4
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.motionPaused) private var motionPaused
        @Environment(\.conversationSight) private var sight

        var body: some View {
            let dot = isQuiet ? large : small
            WorkingDotsLayer(
                color: color, moves: moves && !reduceMotion && !motionPaused && sight.isShown, isQuiet: isQuiet
            )
            .frame(width: dot * WorkingDotsView.width, height: isQuiet ? dot : dot * WorkingDotsView.height)
            .accessibilityHidden(true)
        }
    }

    private struct WorkingDotsLayer: UIViewRepresentable {
        let color: Color
        let moves: Bool
        let isQuiet: Bool

        func makeUIView(context: Context) -> WorkingDotsView { WorkingDotsView(isQuiet: isQuiet) }

        func updateUIView(_ view: WorkingDotsView, context: Context) {
            view.show(color.resolve(in: context.environment).cgColor, moves: moves)
        }
    }

    final class WorkingDotsView: UIView {
        /// In dots: three, as far apart as they are wide, with room above to rise into.
        static let width: CGFloat = 5
        static let height: CGFloat = 1.8

        private let dots = (0..<3).map { _ in CALayer() }
        private var moves = false
        private let isQuiet: Bool

        init(isQuiet: Bool) {
            self.isQuiet = isQuiet
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            for dot in dots {
                if isQuiet { dot.opacity = 0.45 }
                layer.addSublayer(dot)
            }
        }

        required init?(coder: NSCoder) { nil }

        func show(_ color: CGColor, moves: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for dot in dots { dot.backgroundColor = color }
            CATransaction.commit()
            guard self.moves != moves else { return }
            self.moves = moves
            animate()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let size = bounds.width / Self.width
            guard size > 0, dots[0].bounds.width != size else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, dot) in dots.enumerated() {
                dot.frame = CGRect(
                    x: CGFloat(index) * 2 * size, y: bounds.height - size, width: size, height: size)
                dot.cornerRadius = size / 2
            }
            CATransaction.commit()
            animate()
        }

        /// A layer that leaves its window drops its animations.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { animate() }
        }

        private func animate() {
            let period = isQuiet ? 2 : 1.35
            let delay = isQuiet ? 0.24 : 0.14
            let now = CACurrentMediaTime()
            let rise = -0.8 * Double(bounds.width / Self.width)
            for (index, dot) in dots.enumerated() {
                dot.removeAllAnimations()
                guard moves, rise < 0 else { continue }
                let values: [(String, [Double])] =
                    isQuiet
                    ? [("opacity", [0.35, 0.85, 0.35, 0.35])]
                    : [("opacity", [0.42, 1, 0.42, 0.42]), ("transform.translation.y", [0, rise, 0, 0])]
                for (keyPath, frames) in values {
                    let animation = CAKeyframeAnimation(keyPath: keyPath)
                    animation.values = frames
                    animation.keyTimes = isQuiet ? [0, 0.3, 0.6, 1] : [0, 0.26, 0.52, 1]
                    animation.timingFunctions = (0..<3).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
                    animation.duration = period
                    animation.beginTime = now + Double(index) * delay - period
                    animation.repeatCount = .infinity
                    // Kept while the app is in the background.
                    animation.isRemovedOnCompletion = false
                    dot.add(animation, forKey: keyPath)
                }
            }
        }
    }
#endif
