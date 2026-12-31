import AppKit
import ApplicationServices

/// How a reading is written for the chat, whole or around one phrase. What doesn't fit is left out
/// line by line, never within a line, so a reference is always complete.
extension MacWindowTree {
    static let focusLimit = 96
    static let leftOut = "[More of the window was left out.]"

    /// Counted as Unicode scalars, as Hermes counts them.
    static func validFocus(_ text: String) -> Bool {
        (1...focusLimit).contains(text.unicodeScalars.count) && !plain(text).isEmpty
            && !text.unicodeScalars.contains(where: MacTaskText.unsuitable) && !MacWindowPolicy.hidesText(text)
    }

    func report(limit: Int) -> String {
        let lines = referenced
        let texts = lines.map(Self.written)
        func fitting(_ limit: Int) -> Int {
            var used = 0
            return texts.firstIndex { text in
                used += text.utf8.count
                return used > limit
            } ?? texts.count
        }
        var end = fitting(limit)
        guard end < texts.count else { return texts.joined() + (limited ? Self.leftOut : "") }
        // A browser's own controls often come after the page, where they would never be seen.
        var tools = ""
        if lines[end...].contains(where: \.toolbar) {
            let reserve = limit / 4
            tools = "[The window’s toolbar, after the part left out:]\n"
            end = fitting(limit - reserve)
            for index in end..<lines.count where lines[index].toolbar {
                guard tools.utf8.count + texts[index].utf8.count <= reserve else { break }
                tools += texts[index]
            }
        }
        return texts[..<end].joined() + tools + Self.leftOut
    }

    /// The lines that hold `focus`, what they are in, and the lines and controls nearest to them.
    /// It always ends with one line that starts with “[Focus:”.
    func report(focus: String, limit: Int) -> String {
        let focus = Self.plain(focus)
        let lines = referenced
        func holds(_ text: String) -> Bool {
            text.range(of: focus, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        let hits = lines.indices.filter { lines[$0].search.contains(where: holds) }
        let partial = limited ? " Part of the window couldn’t be read.]" : "]"
        guard !hits.isEmpty else { return "[Focus: no matches." + partial }

        let found = Set(hits)
        let texts = lines.indices.map { index in
            let line = lines[index]
            var also = line.toggle
            guard found.contains(index) else { return Self.written(line, also: also) }
            also += line.alternates.prefix(3).map { " also " + Self.quoted($0) }.joined()
            // The match may be past the end of what a line shows.
            if !holds(line.text + also), let whole = line.search.first(where: holds),
                let match = whole.range(of: focus, options: [.caseInsensitive, .diacriticInsensitive])
            {
                let start = whole.index(match.lowerBound, offsetBy: -60, limitedBy: whole.startIndex) ?? whole.startIndex
                also += " … " + Self.quoted(String(whole[start...]))
            }
            return Self.written(line, also: also)
        }

        // Room for the last line and, before each line, for a gap.
        var room = limit - 160
        var shown: Set<Int> = []
        func add(_ indices: [Int]) -> Bool {
            let new = indices.filter { !shown.contains($0) }
            let size = new.reduce(0) { $0 + texts[$1].utf8.count + Self.gap.utf8.count }
            guard size <= room else { return false }
            room -= size
            shown.formUnion(new)
            return true
        }
        func isControl(_ index: Int) -> Bool { !lines[index].suffix.isEmpty }
        // Controls come first, and an exact name before one that only contains the phrase.
        func rank(_ index: Int) -> Int {
            let exact = lines[index].search.contains { $0.compare(focus, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
            return (isControl(index) ? 0 : 2) + (exact ? 0 : 1)
        }
        var matches = 0
        for hit in hits.sorted(by: { (rank($0), $0) < (rank($1), $1) }) {
            var around = [hit]
            var depth = lines[hit].depth
            for index in stride(from: hit - 1, through: 0, by: -1) where lines[index].depth < depth {
                around.append(index)
                depth = lines[index].depth
            }
            if add(around) || add([hit]) { matches += 1 }
        }
        nearest: for distance in 1...12 {
            for hit in hits where shown.contains(hit) {
                for index in [hit - distance, hit + distance]
                where lines.indices.contains(index) && (distance <= 3 || isControl(index)) {
                    guard add([index]) else { break nearest }
                }
            }
        }

        var output = ""
        var last = -1
        for index in shown.sorted() {
            if index > last + 1 { output += Self.gap }
            output += texts[index]
            last = index
        }
        let count = matches == hits.count
            ? "[Focus: \(matches) \(matches == 1 ? "match" : "matches"). Other lines were left out."
            : "[Focus: \(matches) of \(hits.count) matches fit. Use a longer phrase for the rest."
        return output + count + partial
    }

    private static let gap = "…\n"

    private static func written(_ line: Line) -> String { written(line, also: "") }

    private static func written(_ line: Line, also: String) -> String {
        String(repeating: "  ", count: min(line.depth, 12)) + line.text + also + line.suffix + "\n"
    }
}
