import Testing

@testable import HermesKit
@testable import UsualUI

/// Which models iPhone's Model sheet lists, and which it folds away.
struct PhoneModelRowsTests {
    private static func many(_ slug: String, _ count: Int) -> StartProvider {
        ModelProvider(slug: slug, name: slug.capitalized, models: (0..<count).map { "\(slug)-model-\($0)" }).offered
    }

    private let small = [
        ModelProvider(slug: "openrouter", name: "OpenRouter", models: ["x-ai/grok-5", "deepseek/deepseek-v4"]).offered,
        ModelProvider(slug: "anthropic", name: "Anthropic", models: ["claude-opus-5-5"]).offered,
    ]

    @Test func aSmallCatalogIsListedWholeWithTheProviderInUseFirst() {
        let groups = PhoneModelRows.groups(
            small, current: StartModel(name: "claude-opus-5-5", provider: "anthropic"), query: "")
        #expect(groups.map(\.name) == ["Anthropic", "OpenRouter"])
        #expect(groups.map(\.rows.count) == [1, 2])
        #expect(groups.allSatisfy { $0.hidden == 0 && !$0.isFolded })
    }

    @Test func aLargeCatalogFoldsAllButTheProviderInUse() throws {
        let providers = [Self.many("alpha", 30), Self.many("beta", 20)]
        let current = StartModel(name: "beta-model-17", provider: "beta")
        let groups = PhoneModelRows.groups(providers, current: current, query: "")
        let beta = try #require(groups.first)
        #expect(beta.slug == "beta")
        #expect(beta.rows.count == PhoneModelRows.shortlist)
        #expect(beta.rows.contains { $0.model == current })
        #expect(beta.total == 20)
        #expect(groups.last?.isFolded == true)
        #expect(groups.last?.rows.isEmpty == true)
        #expect(groups.last?.total == 30)

        let opened = PhoneModelRows.groups(providers, current: current, query: "", opened: ["alpha"])
        #expect(opened.last?.rows.count == 30)
        #expect(opened.last?.isFolded == false)
    }

    @Test func aSearchReachesWhatIsFoldedByModelOrProvider() {
        let providers = [Self.many("alpha", 30), Self.many("beta", 20)]
        let current = StartModel(name: "alpha-model-0", provider: "alpha")
        let found = PhoneModelRows.groups(providers, current: current, query: " BETA  model-19 ")
        #expect(found.flatMap(\.rows).map(\.model) == [StartModel(name: "beta-model-19", provider: "beta")])
        #expect(PhoneModelRows.groups(providers, current: current, query: "beta").first?.rows.count == 20)
        #expect(PhoneModelRows.groups(providers, current: current, query: "nothing").isEmpty)
    }

    @Test func whatIsOpenedByHandCanBeFoldedAgain() {
        let providers = [Self.many("alpha", 30), Self.many("beta", 20)]
        let current = StartModel(name: "alpha-model-0", provider: "alpha")
        let opened = PhoneModelRows.groups(providers, current: current, query: "", opened: ["alpha", "beta"])
        #expect(opened.map(\.isOpened) == [true, true])
        #expect(opened.map(\.rows.count) == [30, 20])
        // A search and a small catalog list everything themselves: nothing there to fold.
        let found = PhoneModelRows.groups(providers, current: current, query: "model", opened: ["beta"])
        #expect(found.allSatisfy { !$0.isOpened && !$0.isFolded })
        let whole = PhoneModelRows.groups(small, current: nil, query: "", opened: ["anthropic"])
        #expect(whole.allSatisfy { !$0.isOpened })
    }

    @Test func aSearchTakesNamesAsTheyAreTyped() {
        let providers = [
            ModelProvider(
                slug: "openai", name: "OpenAI", models: ["gpt-5.1-codex", "gpt-oss-55b", "claude-opus-5-5"]
            )
            .offered
        ]
        let find = { (query: String) in
            PhoneModelRows.groups(providers, current: nil, query: query).flatMap(\.rows).map(\.model.name)
        }
        #expect(find("gpt5") == ["gpt-5.1-codex"])
        #expect(find("opus55") == ["claude-opus-5-5"])
        // An Arabic keyboard's digits.
        #expect(find("gpt \u{0665}.\u{0661}") == ["gpt-5.1-codex"])
        // A number alone is taken as typed: not 55B.
        #expect(find("5.5") == ["claude-opus-5-5"])
    }

    @Test func theModelInUseIsListedWhenItsProviderNoLongerOffersIt() {
        let current = StartModel(name: "claude-old", provider: "anthropic")
        let groups = PhoneModelRows.groups(small, current: current, query: "")
        #expect(groups.first?.rows.map(\.model.name) == ["claude-old", "claude-opus-5-5"])
    }

    @Test func modelsAndProvidersThatReadTheSameAreToldApart() {
        let twins = [
            ModelProvider(
                slug: "one", name: "Router", models: ["x-ai/grok-5", "mirror/grok-5", "deepseek/deepseek-v4"]
            )
            .offered,
            ModelProvider(slug: "two", name: "Router", models: ["claude-opus-5-5"]).offered,
        ]
        let groups = PhoneModelRows.groups(twins, current: nil, query: "")
        #expect(groups.map(\.name) == ["Router (one)", "Router (two)"])
        #expect(groups.first?.rows.map(\.detail) == ["x-ai/grok-5", "mirror/grok-5", nil])
    }
}
