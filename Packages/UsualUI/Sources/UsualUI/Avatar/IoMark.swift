#if os(iOS)
    import SwiftUI

    /// Io, the app's mark and the main Bot's face until it has a picture of its own: a leaning stone
    /// with a speech bubble's tail and two eyes. It moves once as its state changes, and never loops.
    struct IoMark: View {
        enum Look {
            case ready, thinking, needsYou, away
            /// Tools are running, and a reply just finished well: only its open chat knows (`IoFollowing`).
            case working, done

            /// How far it leans, in degrees.
            var tilt: Double {
                switch self {
                case .ready, .thinking, .away: -10
                case .working: -5
                case .needsYou: 4
                case .done: -12
                }
            }
        }

        var look = Look.ready
        /// The stone's colour, where the Bot has one of its own.
        var tint: RGB?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        static func stone(tint: RGB?) -> RGB { tint ?? RGB(Brand.lilac) }

        /// A dark colour of the Bot's own would hide ink.
        static func eyes(on stone: RGB) -> Color {
            stone.contrastWithWhite > 4.5 ? .white : Color(hex: Brand.ink)
        }

        private var stone: RGB { look == .away ? RGB(Brand.away) : Self.stone(tint: tint) }

        var body: some View {
            ZStack {
                IoStone(tilt: look.tilt).fill(Color(stone))
                IoEyes(tilt: look.tilt, look: look).fill(Self.eyes(on: stone))
            }
            .aspectRatio(1, contentMode: .fit)
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: look)
            .accessibilityHidden(true)
        }
    }

    /// Both are drawn in a 100-unit box, and stay as drawn in a right-to-left layout.
    func ioTransform(in rect: CGRect, tilt: Double) -> CGAffineTransform {
        let scale = min(rect.width, rect.height) / 100
        return CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: scale)
            .rotated(by: tilt * .pi / 180)
            .translatedBy(x: -50, y: -50)
    }

    struct IoStone: Shape {
        var tilt: Double

        var animatableData: Double {
            get { tilt }
            set { tilt = newValue }
        }

        var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

        func path(in rect: CGRect) -> Path {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            var path = Path()
            path.move(to: at(9.1, 36))
            path.addQuadCurve(to: at(18.6, 22.6), control: at(10.3, 27))
            path.addLine(to: at(43, 10.2))
            path.addQuadCurve(to: at(58, 10.3), control: at(50.6, 6.4))
            path.addLine(to: at(82, 22.1))
            path.addQuadCurve(to: at(91.2, 35.6), control: at(90, 26.2))
            path.addLine(to: at(94, 55.4))
            path.addCurve(to: at(62.5, 84.5), control1: at(96.5, 74.2), control2: at(82, 84.5))
            path.addLine(to: at(44, 84.5))
            path.addQuadCurve(to: at(30.5, 88.4), control: at(36, 84.5))
            path.addLine(to: at(24, 92.4))
            path.addQuadCurve(to: at(18.5, 89.6), control: at(18.5, 95.3))
            path.addLine(to: at(18.5, 78.1))
            path.addCurve(to: at(6.1, 55.1), control1: at(10.3, 73.9), control2: at(5, 66.5))
            path.closeSubpath()
            return path.applying(ioTransform(in: rect, tilt: tilt))
        }
    }

    /// What's cut into the stone: its eyes, or while it works or has just finished, a sign in their place.
    struct IoEyes: Shape {
        /// Both eyes, open and looking straight ahead.
        static let open = [
            CGRect(x: 40, y: 38, width: 11.4, height: 24), CGRect(x: 63, y: 38, width: 11.4, height: 24),
        ]
        /// How much further than the stone they lean, in degrees.
        static let lean = -3.0

        var tilt: Double
        let look: IoMark.Look

        var animatableData: Double {
            get { tilt }
            set { tilt = newValue }
        }

        var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

        func path(in rect: CGRect) -> Path {
            var path = Path()
            func eye(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
                path.addRoundedRect(
                    in: CGRect(x: x, y: y, width: width, height: height),
                    cornerSize: CGSize(width: width / 2, height: width / 2), style: .circular)
            }
            func stroke(_ points: [CGPoint], _ width: CGFloat) {
                var line = Path()
                line.addLines(points)
                path.addPath(line.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)))
            }
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            switch look {
            case .ready, .away:
                for open in Self.open { eye(open.minX, open.minY, open.width, open.height) }
            case .thinking:
                eye(36, 35, 11.4, 24)
                eye(59, 35, 11.4, 24)
            case .working:
                // A prompt and its cursor.
                stroke([at(39, 42), at(51, 50), at(39, 58)], 6)
                stroke([at(60, 58), at(74, 58)], 6)
            case .needsYou:
                // One eye narrows under a raised brow.
                eye(43, 38, 11, 24)
                eye(66, 45, 11, 17)
                stroke([at(65, 35), at(77, 31)], 5)
            case .done:
                stroke([at(40, 49), at(51, 59), at(72, 40)], 8.5)
            }
            return path.applying(ioTransform(in: rect, tilt: tilt + Self.lean))
        }
    }
#endif
