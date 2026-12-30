import HermesKit

/// What iPhone's Model sheet lists: the provider in use first, then the others, each narrowed by the
/// search. Apart from the view, so the tests, which run on the Mac, can check it.
enum PhoneModelRows {
    struct Row: Identifiable, Equatable {
        let model: StartModel
        let title: String
        /// The model's own ID, where another of the provider's reads the same.
        let detail: String?

        var id: StartModel { model }
    }

    struct Group: Identifiable, Equatable {
        let slug: String
        let name: String
        let rows: [Row]
        /// How many of its models aren't listed until it's opened.
        let hidden: Int
        /// Only its name shows, with how many it has.
        let isFolded: Bool
        /// Opened by hand, so it can be folded again.
        var isOpened = false

        var id: String { slug }
        var total: Int { rows.count + hidden }
    }

    /// The provider in use starts with this many of its models.
    static let shortlist = 8
    /// A catalog this small is listed whole.
    static let small = 14

    /// `opened`: the providers asked to show every model they have.
    static func groups(
        _ providers: [StartProvider], current: StartModel?, query: String, opened: Set<String> = []
    ) -> [Group] {
        let words = words(in: query)
        let ordered =
            providers.filter { $0.slug == current?.provider } + providers.filter { $0.slug != current?.provider }
        let listsAll = !words.isEmpty || providers.reduce(0) { $0 + $1.models.count } <= small
        return ordered.compactMap { provider in
            let name = name(of: provider.slug, in: providers)
            var models = provider.models
            // The one in use may be outside what the provider lists.
            if let current, current.provider == provider.slug, !models.contains(current.name) {
                models.insert(current.name, at: 0)
            }
            let titles = models.map(ModelControls.short)
            let shared = Dictionary(grouping: titles, by: { $0 }).filter { $0.value.count > 1 }
            let rows = zip(models, titles).compactMap { id, title -> Row? in
                guard matches(words, [id, title, name, provider.slug]) else { return nil }
                return Row(
                    model: StartModel(name: id, provider: provider.slug), title: title,
                    detail: shared[title] == nil ? nil : id)
            }
            if rows.isEmpty { return nil }
            if listsAll { return Group(slug: provider.slug, name: name, rows: rows, hidden: 0, isFolded: false) }
            let isCurrent = provider.slug == current?.provider
            if opened.contains(provider.slug), !isCurrent || rows.count > shortlist + 1 {
                return Group(
                    slug: provider.slug, name: name, rows: rows, hidden: 0, isFolded: false, isOpened: true)
            }
            guard isCurrent else {
                return Group(slug: provider.slug, name: name, rows: [], hidden: rows.count, isFolded: true)
            }
            // Folding one row away behind another saves nothing.
            guard rows.count > shortlist + 1 else {
                return Group(slug: provider.slug, name: name, rows: rows, hidden: 0, isFolded: false)
            }
            var shown = Array(rows.prefix(shortlist))
            if let used = rows.first(where: { $0.model == current }), !shown.contains(used) {
                shown[shortlist - 1] = used
            }
            return Group(
                slug: provider.slug, name: name, rows: shown, hidden: rows.count - shown.count, isFolded: false)
        }
    }

    /// What's typed, as words to find, with an Arabic keyboard's digits read as the names have them.
    private static func words(in query: String) -> [String] {
        let digits = query.map { character in
            character.isASCII ? character : character.wholeNumberValue.flatMap { "\($0)".first } ?? character
        }
        return String(digits).lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Every word is in one of `names`. Names are typed without their dashes and points: "gpt5" finds
    /// `gpt-5.1`. A number alone isn't loosened, or "5.5" would find a 55B.
    private static func matches(_ words: [String], _ names: [String]) -> Bool {
        if words.isEmpty { return true }
        let names = names.map { $0.lowercased() }
        let bare = names.map { $0.filter { $0.isLetter || $0.isNumber } }
        return words.allSatisfy { word in
            if names.contains(where: { $0.contains(word) }) { return true }
            guard word.contains(where: \.isLetter) else { return false }
            let word = word.filter { $0.isLetter || $0.isNumber }
            return bare.contains { $0.contains(word) }
        }
    }

    /// The provider's name, with its ID where two are called the same.
    static func name(of slug: String, in providers: [StartProvider]) -> String {
        guard let name = providers.first(where: { $0.slug == slug })?.name else { return slug }
        return providers.count { $0.name == name } > 1 ? "\(name) (\(slug))" : name
    }
}
