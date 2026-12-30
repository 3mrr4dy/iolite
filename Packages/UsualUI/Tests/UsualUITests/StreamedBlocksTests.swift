import Foundation
import Testing

@testable import UsualUI

/// An answer parsed as it grows has to be the one parsed whole.
@MainActor
struct StreamedBlocksTests {
    private nonisolated static let answers = [
        // Paragraphs, headings, lists that go on past a blank line, a quote and code with blanks in it.
        """
        Here is the plan.

        ## First steps

        1. Check the **backups**

        2. Read `config.yaml`

           It has two parts.

        Then the rest:

        - One
        - Two

        > A quote
        > goes on

        ```swift
        let a = 1

        Words at the margin, in code
        ```

        **Done** with that.

        Last words.
        """,
        """
        الخطة جاهزة.

        ### الخطوات

        أولًا نراجع النسخ.

        | الاسم | السعر |
        | --- | --- |
        | أ | 5 |

        بعد الجدول.
        """,
        // An address given at the end reaches back; so do a formula, HTML and a longer fence.
        "Read [the guide][1].\n\nIt is short.\n\n[1]: https://example.com/guide\n\nBye now.",
        "Start.\n\n$$\nx = 1\n\ny = 2\n$$\n\nThe end is here.",
        "Start.\n\n<div>\n\nInside it.\n\n</div>\n\nAfter it.",
        "Start.\n\n````\n```\n\nStill code here\n````\n\nAfter the code.",
        "It costs $5.\n\nWith $x$ in it.\n\nAnd words after.",
    ]

    @Test(arguments: answers)
    func growingMatchesParsingWhole(answer: String) {
        let streamed = StreamedBlocks()
        for end in answer.indices {
            let draft = String(answer[...end])
            #expect(
                streamed.blocks(of: draft).map(Self.look) == StreamedText.blocks(of: draft).map(Self.look),
                "\(draft.suffix(40))")
        }
    }

    @Test func whatsSettledIsKept() {
        let streamed = StreamedBlocks()
        _ = streamed.blocks(of: "First part.\n\nSecond ")
        #expect(streamed.settled == "First part.\n\n")
        _ = streamed.blocks(of: "First part.\n\nSecond part.\n\nThird part.")
        #expect(streamed.settled == "First part.\n\nSecond part.\n\n")
        // A list can go on past the blank line, so nothing in it settles.
        let list = StreamedBlocks()
        _ = list.blocks(of: "1. One.\n\n2. Two.\n\n3. Three.")
        #expect(list.settled.isEmpty)
    }

    @Test func anotherAnswerStartsOver() {
        let streamed = StreamedBlocks()
        _ = streamed.blocks(of: "First part.\n\nSecond part.")
        let next = streamed.blocks(of: "Something else.")
        #expect(next.map(Self.look) == StreamedText.blocks(of: "Something else.").map(Self.look))
        #expect(streamed.blocks(of: "").isEmpty)
    }

    /// A block as it's drawn. Foundation numbers a document's blocks, and a part starts again at one.
    private static func look(_ block: MarkdownBlock) -> String {
        func text(_ text: AttributedString) -> String {
            text.runs.map { run in
                let style = run.inlinePresentationIntent?.rawValue ?? 0
                return "\(String(text[run.range].characters))|\(style)|\(run.link?.absoluteString ?? "")"
            }
            .joined(separator: "/")
        }
        return switch block {
        case .paragraph(let words): "p \(text(words))"
        case .heading(let level, let words): "h\(level) \(text(words))"
        case .listItem(let marker, let depth, let words): "li \(marker) \(depth) \(text(words))"
        case .quote(let words): "q \(text(words))"
        case .table(let table):
            "table \(table.header.map(text)) \(table.rows.map { $0.map(text) }) \(table.alignments)"
        default: "\(block)"
        }
    }
}
