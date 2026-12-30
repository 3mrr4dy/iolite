#if os(macOS)
    import AppKit
    import SwiftUI
    import Testing

    @testable import UsualUI

    private final class PlacedWidth: @unchecked Sendable { var width: CGFloat? }

    /// Its content's size; notes the width it's placed with.
    private struct RecordsPlacedWidth: Layout {
        let seen: PlacedWidth

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            subviews.first?.sizeThatFits(proposal) ?? .zero
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            seen.width = proposal.width
            subviews.first?.place(at: bounds.origin, proposal: proposal)
        }
    }

    /// Each paragraph reads from its own side, with its words unchanged.
    @MainActor
    struct TextDirectionTests {
        private let arabic = "هذا نص عربي طويل بما يكفي حتى يلتف على أكثر من سطر واحد"

        private func view(_ content: MessageTextContent, width: CGFloat = 300) -> SelectableTextView {
            let view = SelectableTextView()
            view.show(content)
            view.frame = NSRect(origin: .zero, size: view.fittingSize(width: width))
            return view
        }

        private func style(_ view: SelectableTextView, at words: String) throws -> NSParagraphStyle {
            let index = (view.string as NSString).range(of: words).location
            return try #require(
                view.textStorage?.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)
        }

        /// Short words in a bubble are laid out in their own width, not the row's: iOS 27 draws
        /// right-to-left ones from the far edge of what they're placed with.
        @Test func shortWordsArePlacedInTheirOwnWidth() throws {
            let seen = PlacedWidth()
            let host = NSHostingView(
                rootView: UpToWidth(maximum: 300) {
                    HuggedWords { RecordsPlacedWidth(seen: seen) { Color.clear.frame(width: 80, height: 20) } }
                }
                .frame(width: 400, height: 40, alignment: .leading))
            host.frame = NSRect(x: 0, y: 0, width: 400, height: 40)
            host.layoutSubtreeIfNeeded()
            let width = try #require(seen.width)
            #expect(width >= 80 && width < 82)
        }

        @Test(arguments: [
            ("مرحبا", TextDirection.Sides.right), ("مرحبا Hello\n\n12\nنعم 👍", .right), ("Hello مرحبا", .left),
            ("Hello\nمرحبا", .both), ("12 👍", .neither), ("", .neither),
        ])
        func aMessageKnowsTheSidesItsParagraphsReadFrom(text: String, sides: TextDirection.Sides) {
            #expect(TextDirection.sides(of: AttributedString(text)) == sides)
        }

        /// Right-to-left lines iOS laid out at a wider view's far edge are drawn back over their own.
        @Test func linesFarFromTheirViewAreBroughtBack() {
            let lines = [CGRect(x: 220, y: 0, width: 80, height: 20), CGRect(x: 250, y: 20, width: 50, height: 20)]
            #expect(InlineLinkHit.stray(of: lines, em: 17) == 220)
            #expect(InlineLinkHit.stray(of: lines.map { $0.offsetBy(dx: -216, dy: 0) }, em: 17) == 0)
            #expect(InlineLinkHit.stray(of: [], em: 17) == 0)
        }

        @Test(arguments: [
            ("مرحبا Hello", NSWritingDirection.rightToLeft), ("Hello مرحبا", .leftToRight),
            ("12. שלום", .rightToLeft), ("123 🙂", .natural), ("", .natural),
            ("\u{2066}docs.example.com\u{2069} مرحبا", .rightToLeft),
            // As the web's (`bidi.test.ts`).
            ("🟢 ١٢٣!", .natural), ("Harkbook سجّل التجديد بنجاح", .rightToLeft), ("API الجديد شغال", .rightToLeft),
            ("@coder راجع ~/file.ts", .rightToLeft), ("/retry", .leftToRight), ("~/project/file.ts", .leftToRight),
            ("https://example.com مرحبا", .rightToLeft), ("Done. تم تعديل الملف", .rightToLeft),
            ("Build finished — بالعربي", .leftToRight),
            ("OpenAI (the company) أطلقت اليوم نموذجا جديدا للمطورين.", .rightToLeft),
        ])
        func mostOfItsWordsDecide(_ text: String, _ direction: NSWritingDirection) {
            #expect(TextDirection.of(text) == direction)
        }

        @Test func eachLineYouTypedReadsItsOwnWay() throws {
            let text = "Hello\nمرحبا\n\nBye"
            let view = view(.mine(text, size: 15))
            #expect(view.string == text)
            #expect(try style(view, at: "Hello").baseWritingDirection == .leftToRight)
            #expect(try style(view, at: "مرحبا").baseWritingDirection == .rightToLeft)
            #expect(try style(view, at: "Bye").baseWritingDirection == .leftToRight)
        }

        @Test func aRightToLeftReplyIsAsWideAsItsLinesAndEndsAtItsRightEdge() throws {
            for markdown in [arabic, "- \(arabic)", "> \(arabic)"] {
                let view = view(.reply(MarkdownBlock.parse(markdown), size: 15))
                let layout = try #require(view.layoutManager)
                let container = try #require(view.textContainer)
                layout.ensureLayout(for: container)
                // The width it asked for holds the lines it measured.
                #expect(ceil(layout.usedRect(for: container).height) == view.frame.height)
            }
            let short = view(.reply(MarkdownBlock.parse("مرحبا"), size: 15))
            #expect(short.frame.width < 60)
        }

        /// A plain reply's: a short answer starts at the column's right edge, as a long one does.
        @Test func aShortRightToLeftReplyFillsTheColumn() throws {
            func width(_ markdown: String, fills: Bool = true) -> CGFloat {
                let words = MessageText(content: .reply(MarkdownBlock.parse(markdown), size: 15))
                    .environment(\.replyFillsColumn, fills)
                return NSHostingController(rootView: words).sizeThatFits(in: CGSize(width: 600, height: 1000)).width
            }
            #expect(width("مرحبا") == 600)
            #expect(width("Hermes هو الأفضل") == 600)
            #expect(width("Hello") < 100)
            // In a bubble it's as wide as its words.
            #expect(width("مرحبا", fills: false) < 100)
        }

        @Test func aCommandDoesNotTurnAnArabicSentence() throws {
            let reply = view(.reply(MarkdownBlock.parse("`yarn run test now` جاهز\n\n123"), size: 15))
            #expect(try style(reply, at: "جاهز").baseWritingDirection == .rightToLeft)
            // A number alone stays with the paragraph before it.
            #expect(try style(reply, at: "123").baseWritingDirection == .rightToLeft)
        }

        @Test func codeStaysLeftToRight() throws {
            let block = view(.code("// مرحبا\nمرحبا = 1", size: 13))
            #expect(try style(block, at: "// ").baseWritingDirection == .leftToRight)
            let reply = view(.reply(MarkdownBlock.parse("استخدم `--flag` الآن"), size: 15))
            let index = (reply.string as NSString).range(of: "--flag").location
            #expect(reply.textStorage?.attribute(.writingDirection, at: index, effectiveRange: nil) != nil)
            #expect(try style(reply, at: "استخدم").baseWritingDirection == .rightToLeft)
        }
    }
#endif
