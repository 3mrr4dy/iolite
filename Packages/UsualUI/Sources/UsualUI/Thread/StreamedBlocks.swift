import Foundation

/// `StreamedText.blocks` for one answer as it grows: what's settled is parsed once, and each lot of
/// words parses only what follows it. Parsed whole each time, a long answer took longer with every
/// word, on the main thread. It cuts only where Markdown can't reach across; anything else is
/// parsed whole.
@MainActor final class StreamedBlocks {
    /// The start of the answer that's parsed for good.
    private(set) var settled = ""
    private var settledBlocks: [MarkdownBlock] = []
    private var last: (text: String, blocks: [MarkdownBlock])?

    func blocks(of draft: String) -> [MarkdownBlock] {
        let text = StreamedText.shown(draft)
        if let last, last.text == text { return last.blocks }
        let blocks = parse(text)
        last = (text, blocks)
        return blocks
    }

    private func parse(_ text: String) -> [MarkdownBlock] {
        // By bytes: `hasPrefix` compares letters by their canonical form, which is slower.
        if !text.utf8.starts(with: settled.utf8) { forget() }
        var rest = text[text.utf8.index(text.startIndex, offsetBy: settled.utf8.count)...]
        if !settled.isEmpty, !Self.startsAfresh(rest) {
            forget()
            rest = text[...]
        }
        guard let end = Self.settledEnd(of: rest) else {
            forget()
            return StreamedText.parse(text)
        }
        if end > rest.startIndex {
            let more = String(rest[..<end])
            settledBlocks += StreamedText.parse(more)
            settled += more
        }
        return settledBlocks + StreamedText.parse(String(rest[end...]))
    }

    private func forget() {
        settled = ""
        settledBlocks = []
    }

    /// Where the last part begins that nothing before it can change; the start when there's one
    /// part. `nil` when something in `text` can reach across a blank line.
    static func settledEnd(of text: Substring) -> Substring.Index? {
        // A link's address given further down, and a formula over several paragraphs.
        if ["]:", "$$", #"\["#].contains(where: { text.contains($0) }) { return nil }
        var end = text.startIndex
        var fence: Character?
        var afterBlank = false
        var start = text.startIndex
        while start < text.endIndex {
            let lineEnd = text[start...].firstIndex(of: "\n") ?? text.endIndex
            let line = text[start..<lineEnd]
            let words = line.trimmingCharacters(in: .whitespaces)
            if line.contains("```") || line.contains("~~~") {
                // Only the plain kind, at the start of its line, is sure to open and close here.
                guard let mark = line.first, "`~".contains(mark), line.prefix(while: { $0 == mark }).count == 3
                else { return nil }
                let info = words.dropFirst(3)
                if let open = fence {
                    guard mark == open, info.isEmpty else { return nil }
                    fence = nil
                } else {
                    guard !info.contains(mark) else { return nil }
                    fence = mark
                }
            } else if fence == nil {
                // HTML can go on past a blank line.
                if words.hasPrefix("<") { return nil }
                if afterBlank, startsAfresh(line) { end = start }
            }
            afterBlank = words.isEmpty
            start = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
        }
        return end
    }

    /// After a blank line, words at the margin end the list, quote or table above them. A number or
    /// a sign could be the same list going on.
    private static func startsAfresh(_ line: Substring) -> Bool {
        let words = line.hasPrefix("**") ? line.dropFirst(2) : line.drop { $0 == "#" }
        return words.first.map { $0.isLetter || (words.startIndex > line.startIndex && $0 == " ") } == true
            && !line.hasPrefix("** ")
    }
}
