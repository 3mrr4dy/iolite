import Foundation

/// How a Bot's drawn face moves while it works (`WorkingFace`): one loop, the same whatever the Bot does.
/// It looks along the dots with its head tilted, blinks and settles; rests; thinks something over, up to
/// one side and then the other, and nods; rests again. The eyes go first and the head follows. The web's
/// `workingFace.css` has the same times and amounts.
enum FaceGestures {
    /// One value over the loop, at times from 0 to 1. Two equal values in a row hold it.
    struct Track: Equatable, Sendable {
        let times: [Double]
        let values: [Double]

        fileprivate init(_ keys: [(at: Double, value: Double)]) {
            times = keys.map { $0.at / 100 }
            values = keys.map(\.value)
        }
    }

    /// A cubic Bézier's two control points.
    struct Curve: Equatable, Sendable {
        let x1: Float
        let y1: Float
        let x2: Float
        let y2: Float
    }

    static let period: TimeInterval = 12
    /// What the head turns about, in parts of the face: its foot.
    static let pivot = CGPoint(x: 0.5, y: 0.88)

    static let gazeCurve = Curve(x1: 0.35, y1: 0, x2: 0.1, y2: 1)
    static let headCurve = Curve(x1: 0.35, y1: 0, x2: 0.15, y2: 1)
    static let eyesCurve = Curve(x1: 0.42, y1: 0, x2: 0.58, y2: 1)

    /// Where the eyes go, in hundredths of the face.
    static let gazeX = gaze(\.x)
    static let gazeY = gaze(\.y)

    /// Degrees.
    static let tilt = Track([
        (0, 0), (5, 0), (11, 7), (23, 7), (28.5, -3), (33, 0), (44.5, 0), (51, -6), (57, -6), (63, 3), (69, 3),
        (73, 4), (77, -1), (82, 0), (100, 0),
    ])
    /// Down, in hundredths of the face.
    static let nod = Track([(0, 0), (69, 0), (73, 5.4), (77, -2.2), (82, 0), (100, 0)])
    /// The eyes' length: a little longer when something catches them, and three blinks, never evenly apart.
    static let eyes = Track([
        (0, 1), (4, 1), (7, 1.1), (12, 1.1), (15, 1), (23.6, 1), (24.4, 0.1), (25.6, 1), (73.5, 1), (74.4, 0.1),
        (75.8, 1), (91, 1), (91.8, 0.1), (93, 1), (100, 1),
    ])

    private static func gaze(_ axis: KeyPath<CGPoint, CGFloat>) -> Track {
        let looks: [(from: Double, to: Double, at: CGPoint)] = [
            (0, 4, .zero), (7, 12, CGPoint(x: 8, y: 1)), (14, 22.5, CGPoint(x: 11, y: 2)), (26, 43, .zero),
            (46.5, 56, CGPoint(x: -7, y: -7)), (59.5, 68, CGPoint(x: 6, y: -8)), (71, 74, CGPoint(x: 1, y: 6)),
            (78, 100, .zero),
        ]
        return Track(
            looks.flatMap { [($0.from, Double($0.at[keyPath: axis])), ($0.to, Double($0.at[keyPath: axis]))] })
    }
}
