import Testing

@testable import UsualUI

/// What of a session's unfinished answer shows.
struct StreamedTextTests {
    @Test(arguments: [
        // Half a word waits, in Arabic too.
        ("Tests pas", "Tests"), ("Tests pass ", "Tests pass"), ("Done.", "Done."), ("تم تجهيز الاخت", "تم تجهيز"),
        // So does what could still be something else.
        ("Total\n- ", "Total"), ("See\nMEDIA:/tmp/a b ", "See"), ("Look\n::preview{file=\"a b ", "Look"),
        ("Read [the guide](https://example.com/a", "Read"), ("Open https://example.com/a", "Open"),
        ("Costs\n| Plan | Price |\n", "Costs\n| Plan | Price |"), ("Costs\n| Plan | Pr", "Costs"),
        ("Seen <!-- hidden ", "Seen"),
        // Bold and code are drawn as they'll be, not as their signs.
        ("It is **very good ", "It is **very good**"), ("Run `swift test ", "Run `swift test`"),
    ])
    func theEndWaits(draft: String, shown: String) {
        #expect(StreamedText.shown(draft) == shown)
    }

    @Test func filesWaitForTheFinishedMessage() {
        let blocks = StreamedText.blocks(of: "Here.\nMEDIA:/tmp/plan.png\nMore words.")
        #expect(blocks.count == 2)
        #expect(!blocks.contains { if case .media = $0 { true } else { false } })
    }

    @Test func nothingShowsBeforeTheFirstWord() {
        #expect(StreamedText.blocks(of: "").isEmpty)
        #expect(StreamedText.blocks(of: "He").isEmpty)
    }

    private static let long = """
        Here is the plan, in **three** parts.

        # First

        Some words over
        two lines.

        - one
        - two

          still in two

        - three

        1. first

        2. second

        > quoted

        > again

        After the list.

        ```swift
        let a = 1

        let b = 2
        ```

        | Plan | Price |
        | --- | --- |
        | A | 1 |

        أهلًا، هذه فقرة عربية.

        $$
        x = 1

        y = 2
        $$

        **Done.** That is all.
        """

    /// Laid out in parts, the reply is the one the finished message will be.
    @Test func thePartsAreTheWholeReply() {
        let parts = StreamedText.parts(of: Self.long)
        #expect(parts.count > 5)
        #expect(parts.filter(\.isOpen).count == 1)
        #expect(parts.map(\.text).joined() == Self.long)
        #expect(told(parts.flatMap(StreamedText.blocks(of:))) == told(StreamedText.blocks(of: Self.long)))
    }

    /// Each block's kind and words, without the attributes, which number a block by its place in what
    /// was parsed.
    private func told(_ blocks: [MarkdownBlock]) -> [String] {
        blocks.map { String(describing: $0).replacing(/\{[^{}]*\}/, with: "") }
    }

    /// Words that come later never change a part that's done, so it's never laid out again.
    @Test func aDonePartNeverChanges() {
        var known: [StreamedText.Part] = []
        for end in Self.long.indices {
            let done = StreamedText.parts(of: String(Self.long[..<end])).filter { !$0.isOpen }
            #expect(Array(done.prefix(known.count)) == known)
            known = done
        }
        #expect(!known.isEmpty)
    }

    /// A list with room between its items is one list, and code is one block, blank lines and all.
    @Test func aListACodeBlockAndHTMLStayInOnePart() {
        #expect(StreamedText.parts(of: "- one\n\n- two\n\n1. three\n\n  more").count == 1)
        #expect(StreamedText.parts(of: "```\none\n\ntwo\n\nthree").count == 1)
        #expect(StreamedText.parts(of: "<!-- one\n\ntwo\n\nthree -->").count <= 1)
    }

    @Test func nothingWrittenHasNoParts() {
        #expect(StreamedText.parts(of: "").isEmpty)
        #expect(StreamedText.parts(of: "He").isEmpty)
    }
}
