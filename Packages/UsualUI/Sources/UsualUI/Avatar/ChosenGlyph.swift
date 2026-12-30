import HermesKit
import SwiftUI

extension Contact {
    /// Its glyph in the shape chosen on the web. Always `nil` on the Mac, which draws its own (`BotGlyph`).
    var chosenGlyph: BotGlyphStyle? {
        #if os(iOS)
            BotGlyphStyle(chosen: shape, id: botID, tint: tint, isMain: isMainBot)
        #else
            nil
        #endif
    }
}

#if os(iOS)
    /// A Bot's chosen shape on iPhone, with its eyes, holding still.
    struct ChosenGlyph: View {
        let style: BotGlyphStyle
        /// At actual size, which the eyes' weight goes by.
        let size: CGFloat
        var cutOut = false

        var body: some View {
            BoxDrawing(path: style.form.outline)
                .fill(Color(style.body))
                .overlay { BoxDrawing(path: eyes).fill(Color(style.eyes)) }
                .background {
                    if cutOut {
                        BoxDrawing(path: style.form.outline)
                            .stroke(Theme.window, style: StrokeStyle(lineWidth: 4, lineJoin: .round))
                    }
                }
        }

        private var eyes: Path {
            let eyes = GlyphEyes(size: size)
            let eye = CGRect(x: -eyes.width / 2, y: -eyes.length / 2, width: eyes.width, height: eyes.length)
            var path = Path()
            for centre in eyes.centres(face: style.face) {
                path.addPath(
                    Path(roundedRect: eye, cornerRadius: eyes.width / 2, style: .circular),
                    transform: CGAffineTransform(translationX: centre.x, y: centre.y)
                        .rotated(by: GlyphEyes.slant * .pi / 180))
            }
            return path
        }
    }

    /// A path drawn in the glyphs' box, the same way round in right-to-left.
    private struct BoxDrawing: Shape {
        let path: Path

        var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

        func path(in rect: CGRect) -> Path {
            path.applying(
                CGAffineTransform(translationX: rect.minX, y: rect.minY)
                    .scaledBy(x: rect.width / GlyphForm.box, y: rect.height / GlyphForm.box))
        }
    }
#endif
