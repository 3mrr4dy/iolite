#if os(iOS)
    import HermesKit
    import SwiftUI

    /// The model and thinking level for the session about to start. It changes no defaults.
    struct PhoneStartModelSheet: View {
        let settings: StartSettings
        let botName: String
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.2) }

        var body: some View {
            PhoneModelSheet(
                model: settings.model, standard: settings.standard, providers: settings.providers,
                thinking: settings.thinking, level: settings.reasoning,
                label: { settings.label(of: $0) ?? ModelControls.name(of: $0) },
                scope: String(localized: "For this session only. \(botName)'s defaults stay as they are."),
                isLoading: settings.isLoading, problem: settings.problem,
                load: { await settings.load() },
                choose: { model in withAnimation(motion) { settings.setModel(model) } },
                setLevel: { settings.setReasoning($0) },
                clearLevel: { settings.useDefaultThinking() },
                levelNote: settings.reasoning == nil
                    ? settings.recommended.map { level in
                        let name = settings.label(of: level) ?? ModelControls.name(of: level)
                        return String(localized: "This model's own default is \(name).")
                    } : nil,
                reset: settings.isPicked
                    ? .init(label: String(localized: "Use \(botName)'s Defaults")) {
                        withAnimation(motion) { settings.reset() }
                    } : nil
            ) { EmptyView() }
        }
    }

    /// The model and thinking level of a chat. A pick changes this chat only; `agentDefault` is given
    /// where Make Default is offered too (the profile).
    struct PhoneChatModelSheet: View {
        let thread: ChatThread
        let agentName: String
        var agentDefault: AgentDetails?
        var offersDefault = false
        @State private var picking = ModelPicking()
        @State private var switching: StartModel?
        @State private var isLoading = false

        var body: some View {
            let model = thread.model
            let current = model.map { StartModel(name: $0.name, provider: $0.provider) }
            let standard = agentDefault?.model.map {
                StartModel(name: $0, provider: agentDefault?.provider ?? current?.provider ?? "")
            }
            let locked = thread.modelSwitchUnavailable
            PhoneModelSheet(
                model: current, standard: standard, providers: thread.modelProviders.map(\.offered),
                thinking: model.map { thread.thinking(of: $0) } ?? .none,
                level: model.flatMap { thread.shownReasoning($0) },
                label: { level in
                    model.flatMap { thread.reasoningLabel(of: level, for: $0) } ?? ModelControls.name(of: level)
                },
                scope: String(localized: "Changes this chat only. \(agentName)'s defaults stay as they are."),
                isLoading: isLoading,
                problem: locked == nil ? String(localized: "Couldn't load the models.") : nil,
                locked: locked, switching: switching,
                load: load, choose: choose, setLevel: { thread.setReasoning($0) }
            ) {
                if offersDefault, let current, current != standard {
                    Button {
                        Task { await picking.makeDefault(in: thread) }
                    } label: {
                        Text("Make Default for \(agentName)")
                            .scaledFont(size: 17, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                            .underline()
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.clickable)
                    .padding(.top, 14)
                }
            }
            // Asked here: an alert can't come up under the sheet.
            .modelPickingAlerts(picking, thread: thread)
        }

        private func load() async {
            isLoading = thread.modelProviders.isEmpty
            await thread.loadModels()
            isLoading = false
        }

        private func choose(_ model: StartModel) {
            guard switching == nil else { return }
            switching = model
            Task {
                await picking.switchTo(model.name, provider: model.provider, in: thread)
                switching = nil
            }
        }
    }
#endif
