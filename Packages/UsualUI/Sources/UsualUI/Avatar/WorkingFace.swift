#if os(iOS)
    import SwiftUI

    /// A Bot's drawn face in its capsule, looking about while it works (`FaceGestures`). Core Animation
    /// moves it, so no view is drawn again for a frame. At rest it's the same drawing as the avatar's.
    struct WorkingFace: View {
        enum Figure: Equatable {
            case io(tint: RGB?)
            case glyph(BotGlyphStyle, size: CGFloat)
        }

        let figure: Figure
        let moves: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.motionPaused) private var motionPaused
        @Environment(\.conversationSight) private var sight

        var body: some View {
            FaceLayer(figure: figure, moves: moves && !reduceMotion && !motionPaused && sight.isShown)
                .accessibilityHidden(true)
        }
    }

    private struct FaceLayer: UIViewRepresentable {
        let figure: WorkingFace.Figure
        let moves: Bool

        func makeUIView(context: Context) -> FaceView { FaceView() }

        func updateUIView(_ view: FaceView, context: Context) { view.show(figure, moves: moves) }
    }

    private final class FaceView: UIView {
        /// Turns and nods, with everything in it.
        private let head = CALayer()
        private let outline = CAShapeLayer()
        /// Holds the eyes, and goes where they look.
        private let gaze = CALayer()
        private let eyes = [CAShapeLayer(), CAShapeLayer()]
        private var figure: WorkingFace.Figure?
        private var moves = false
        private var drawn = CGSize.zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            head.anchorPoint = FaceGestures.pivot
            layer.addSublayer(head)
            head.addSublayer(outline)
            head.addSublayer(gaze)
            for eye in eyes { gaze.addSublayer(eye) }
        }

        required init?(coder: NSCoder) { nil }

        func show(_ figure: WorkingFace.Figure, moves: Bool) {
            if self.figure != figure {
                self.figure = figure
                draw()
            }
            guard self.moves != moves else { return }
            self.moves = moves
            if moves { move() } else { settle() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard !bounds.isEmpty, bounds.size != drawn else { return }
            drawn = bounds.size
            draw()
            // The distances go by its size.
            if moves { move() }
        }

        /// A layer that leaves its window drops its animations.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, moves { move() }
        }

        private func draw() {
            guard let figure, !bounds.isEmpty else { return }
            let box = CGRect(origin: .zero, size: bounds.size)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            head.bounds = box
            head.position = CGPoint(x: box.width * FaceGestures.pivot.x, y: box.height * FaceGestures.pivot.y)
            for layer in [outline, gaze] { layer.frame = box }
            switch figure {
            case .io(let tint):
                let stone = IoMark.stone(tint: tint)
                outline.path = IoStone(tilt: IoMark.Look.ready.tilt).path(in: box).cgPath
                let turned = IoMark.Look.ready.tilt + IoEyes.lean
                let place = ioTransform(in: box, tilt: turned)
                let unit = min(box.width, box.height) / 100
                fill(Color(stone), eyes: IoMark.eyes(on: stone))
                for (eye, open) in zip(eyes, IoEyes.open) {
                    shape(
                        eye, CGSize(width: open.width * unit, height: open.height * unit),
                        at: CGPoint(x: open.midX, y: open.midY).applying(place), turned: turned)
                }
            case .glyph(let style, let size):
                let unit = box.width / GlyphForm.box
                outline.path = style.form.outline.applying(CGAffineTransform(scaleX: unit, y: unit)).cgPath
                fill(Color(style.body), eyes: Color(style.eyes))
                let measures = GlyphEyes(size: size)
                for (eye, centre) in zip(eyes, measures.centres(face: style.face)) {
                    shape(
                        eye, CGSize(width: measures.width * unit, height: measures.length * unit),
                        at: CGPoint(x: centre.x * unit, y: centre.y * unit), turned: GlyphEyes.slant)
                }
            }
            CATransaction.commit()
        }

        private func fill(_ body: Color, eyes ink: Color) {
            outline.fillColor = UIColor(body).cgColor
            for eye in eyes { eye.fillColor = UIColor(ink).cgColor }
        }

        private func shape(_ eye: CAShapeLayer, _ size: CGSize, at centre: CGPoint, turned degrees: Double) {
            eye.transform = CATransform3DIdentity
            eye.bounds = CGRect(origin: .zero, size: size)
            eye.position = centre
            eye.path =
                Path(roundedRect: eye.bounds, cornerRadius: size.width / 2, style: .circular).cgPath
            eye.setValue(degrees * .pi / 180, forKeyPath: "transform.rotation.z")
        }

        // MARK: Moving

        private struct Motion {
            let layer: CALayer
            let keyPath: String
            let track: FaceGestures.Track
            let curve: FaceGestures.Curve
            let scale: Double
            var rest = 0.0
        }

        private var motions: [Motion] {
            let part = Double(bounds.width) / 100
            return [
                Motion(
                    layer: head, keyPath: "transform.rotation.z", track: FaceGestures.tilt,
                    curve: FaceGestures.headCurve, scale: .pi / 180),
                Motion(
                    layer: head, keyPath: "transform.translation.y", track: FaceGestures.nod,
                    curve: FaceGestures.headCurve, scale: part),
                Motion(
                    layer: gaze, keyPath: "transform.translation.x", track: FaceGestures.gazeX,
                    curve: FaceGestures.gazeCurve, scale: part),
                Motion(
                    layer: gaze, keyPath: "transform.translation.y", track: FaceGestures.gazeY,
                    curve: FaceGestures.gazeCurve, scale: part),
            ]
                + eyes.map {
                    Motion(
                        layer: $0, keyPath: "transform.scale.y", track: FaceGestures.eyes,
                        curve: FaceGestures.eyesCurve, scale: 1, rest: 1)
                }
        }

        private func move() {
            guard !bounds.isEmpty else { return }
            for motion in motions {
                let animation = CAKeyframeAnimation(keyPath: motion.keyPath)
                animation.values = motion.track.values.map { $0 * motion.scale }
                animation.keyTimes = motion.track.times.map { NSNumber(value: $0) }
                let curve = motion.curve
                let timing = CAMediaTimingFunction(controlPoints: curve.x1, curve.y1, curve.x2, curve.y2)
                animation.timingFunctions = Array(repeating: timing, count: motion.track.times.count - 1)
                animation.duration = FaceGestures.period
                animation.repeatCount = .infinity
                // Kept while the app is in the background.
                animation.isRemovedOnCompletion = false
                motion.layer.add(animation, forKey: motion.keyPath)
            }
        }

        /// Comes to rest from wherever it was looking.
        private func settle() {
            for motion in motions {
                let now = motion.layer.presentation()?.value(forKeyPath: motion.keyPath)
                motion.layer.removeAnimation(forKey: motion.keyPath)
                guard let now, !UIAccessibility.isReduceMotionEnabled else { continue }
                let animation = CABasicAnimation(keyPath: motion.keyPath)
                animation.fromValue = now
                animation.toValue = motion.rest
                animation.duration = 0.3
                animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                motion.layer.add(animation, forKey: motion.keyPath)
            }
        }
    }
#endif
