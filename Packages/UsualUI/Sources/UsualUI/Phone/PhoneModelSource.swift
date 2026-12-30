#if os(iOS)
    import HermesKit
    import SwiftUI

    /// The model behind a message box, for its button, its menu and its sheet: an open chat's, which
    /// a pick changes for that chat, or the next session's, which is made with what you pick.
    @MainActor enum PhoneModelSource {
        case chat(ChatThread, botName: String, standard: AgentDetails?)
        /// `saved`: the Bot's model as the roster has it, until its catalog is read.
        case start(StartSettings, botName: String, saved: String?)

        var botName: String {
            switch self {
            case .chat(_, let name, _), .start(_, let name, _): name
            }
        }

        var current: StartModel? {
            switch self {
            case .chat(let thread, _, _): thread.model.map { StartModel(name: $0.name, provider: $0.provider) }
            case .start(let settings, _, _): settings.model
            }
        }

        /// The model's name on the button.
        var name: String {
            let saved: String? = if case .start(_, _, let saved) = self { saved } else { nil }
            return (current?.name ?? saved).map(ModelControls.short) ?? String(localized: "Model")
        }

        var maker: ModelMaker? {
            if let current { return .of(model: current.name, provider: current.provider) }
            if case .start(_, _, let saved?) = self { return .of(model: saved, provider: "") }
            return nil
        }

        /// What the Bot starts on.
        var standard: StartModel? {
            switch self {
            case .chat(let thread, _, let details):
                details?.model.map {
                    StartModel(name: $0, provider: details?.provider ?? thread.model?.provider ?? "")
                }
            case .start(let settings, _, _): settings.standard
            }
        }

        /// The chosen model's provider first.
        var providers: [StartProvider] {
            let all =
                switch self {
                case .chat(let thread, _, _): thread.modelProviders.map(\.offered)
                case .start(let settings, _, _): settings.providers
                }
            let slug = current?.provider
            return all.filter { $0.slug == slug } + all.filter { $0.slug != slug }
        }

        var isLoading: Bool {
            if case .start(let settings, _, _) = self { return settings.isLoading }
            return false
        }

        /// Why there's nothing to pick from, or why picking can't work now.
        var problem: String? {
            switch self {
            case .chat(let thread, _, _): thread.modelSwitchUnavailable
            case .start(let settings, _, _): settings.problem
            }
        }

        func load() async {
            switch self {
            case .chat(let thread, _, _): await thread.loadModelsAndUsage()
            case .start(let settings, _, _): await settings.load()
            }
        }

        // MARK: - Picking

        func pick(_ model: StartModel, with picking: ModelPicking) {
            guard model != current else { return }
            switch self {
            case .chat(let thread, _, _):
                Task { await picking.switchTo(model.name, provider: model.provider, in: thread) }
            case .start(let settings, _, _): settings.setModel(model)
            }
        }

        /// The levels to slide between, weakest first; fewer than two is nothing to choose.
        var levels: [ReasoningLevel] {
            switch self {
            case .chat(let thread, _, _):
                guard let model = thread.model, thread.takesReasoning(model) else { return [] }
                return thread.reasoningLevels(for: model)
            case .start(let settings, _, _):
                if case .choice(let levels) = settings.thinking { return levels }
                return []
            }
        }

        /// The level set, `nil` while it's left to the model or the Bot.
        var level: ReasoningLevel? {
            switch self {
            case .chat(let thread, _, _): thread.model.flatMap(thread.shownReasoning)
            case .start(let settings, _, _): settings.reasoning
            }
        }

        /// Where the knob rests while nothing is set.
        var restingLevel: ReasoningLevel? {
            if case .start(let settings, _, _) = self, let recommended = settings.recommended { return recommended }
            return levels.isEmpty ? nil : ReasoningLevel.medium.nearest(in: levels)
        }

        func setLevel(_ level: ReasoningLevel) {
            guard level != self.level else { return }
            switch self {
            case .chat(let thread, _, _): thread.setReasoning(level)
            case .start(let settings, _, _): settings.setReasoning(level)
            }
        }

        func word(for level: ReasoningLevel) -> String {
            if case .start(let settings, _, _) = self, let label = settings.label(of: level) { return label }
            return ModelControls.name(of: level)
        }

        /// The few models the quick menu offers: the one in use, the Bot's own, then the provider's
        /// first, then the first of each other provider.
        static func shortlist(
            current: StartModel?, standard: StartModel?, providers: [StartProvider], limit: Int = 5
        ) -> [StartModel] {
            var list: [StartModel] = []
            let own = providers.first?.models.prefix(3).map { StartModel(name: $0, provider: providers[0].slug) } ?? []
            let others = providers.dropFirst().compactMap { provider in
                provider.models.first.map { StartModel(name: $0, provider: provider.slug) }
            }
            for model in [current, standard].compactMap(\.self) + own + others where !list.contains(model) {
                list.append(model)
                if list.count == limit { break }
            }
            return list
        }
    }
#endif
