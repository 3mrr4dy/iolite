#if os(iOS)
    import HermesKit
    import SwiftUI

    /// What an iPhone message box offers besides typing, shown beside Send only once the box is open:
    /// the model, and on Home the Bot the session is with.
    @MainActor struct PhoneBoxTools {
        var model: PhoneModelSource? = nil
        var bot: PhoneBotChoice? = nil
        /// Home's box, which is what the page is for: at its full width at rest, with the model
        /// one tap away, and the voice call the bar would have.
        var isHome = false
        var startCall: (() -> Void)? = nil
        /// Goes up when something outside asks for the keyboard, as New Session does.
        var focusAsks = 0
    }

    /// Whom a new session is with.
    @MainActor struct PhoneBotChoice {
        let bots: [Contact]
        let chosen: Contact
        let hasDraft: (Contact) -> Bool
        let choose: (Contact) -> Void
    }

    extension EnvironmentValues {
        @Entry var phoneBoxTools: PhoneBoxTools? = nil
        /// The saved prompts of the gateway in use, for a message box's `+`.
        @Entry var savedPrompts: SavedPromptLibrary? = nil
    }

    /// A button in the box that opens one of its panels, told where it stands.
    struct PhonePanelButton<Label: View, Content: View>: View {
        let title: LocalizedStringKey
        let width: CGFloat
        @ViewBuilder let content: () -> Content
        @ViewBuilder let label: () -> Label
        /// Unobserved: it moves with the keyboard on every frame, and only a tap reads it.
        @State private var frame = Unobserved(CGRect.zero)
        @Environment(\.phonePanels) private var panels
        @Environment(\.phoneBoxPlace) private var box
        @State private var opened = 0

        var body: some View {
            Button {
                opened += 1
                show()
            } label: {
                label().contentShape(Rectangle())
            }
            .buttonStyle(PhoneIconPress())
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                frame.value = $0
            }
            .sensoryFeedback(.impact(weight: .light), trigger: opened)
            #if DEBUG && targetEnvironment(simulator)
                .task {
                    // The hosted simulator's screenshot of the model's menu.
                    guard ProcessInfo.processInfo.environment["USUALBOT_DEMO"] == "ModelMenu", title == "Model"
                    else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    if !Task.isCancelled { show() }
                }
            #endif
        }

        private func show() {
            guard let box else { return }
            panels?.show(from: frame.value, in: box, width: width, label: title, content)
        }
    }

    /// Something `+` offers.
    struct PhoneBoxAction: Identifiable {
        let title: LocalizedStringKey
        let systemImage: String
        let run: () -> Void

        var id: String { systemImage }
    }

    /// One of the box's bare icons, as large as its round buttons.
    struct PhoneBoxIcon: View {
        let systemImage: String
        @Environment(\.composerButtonSize) private var size

        var body: some View {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.6))
                .foregroundStyle(Theme.ink)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
    }

    /// A bare icon that gives a little under the finger.
    struct PhoneIconPress: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed ? 0.88 : 1)
                .animation(.snappy(duration: 0.15), value: configuration.isPressed)
        }
    }

    /// The model's button in the box: its maker's logo, and its name and thinking once the box has a
    /// row of its own for them.
    struct PhoneModelButton: View {
        let source: PhoneModelSource
        let picking: ModelPicking
        let showsName: Bool
        let showAll: () -> Void
        @Environment(\.composerButtonSize) private var size
        @Environment(\.phonePanels) private var panels

        var body: some View {
            PhonePanelButton(title: "Model", width: 346) {
                PhoneModelMenu(source: source, picking: picking, showAll: showAll) { [panels] in panels?.close() }
            } label: {
                HStack(spacing: 6) {
                    if let maker = source.maker {
                        MakerMark(maker: maker, size: size * 0.58)
                    } else {
                        Image(systemName: "cpu").font(.system(size: size * 0.55)).foregroundStyle(Theme.ink)
                    }
                    if showsName {
                        Text(verbatim: source.name).foregroundStyle(Theme.ink)
                        if let level = source.level {
                            Text(verbatim: source.word(for: level)).foregroundStyle(Theme.secondaryInk)
                        }
                    }
                }
                .scaledFont(size: 15)
                .lineLimit(1)
                .padding(.horizontal, showsName ? 8 : 0)
                .frame(minWidth: size, minHeight: size)
            }
            .accessibilityLabel(Text("Model: \(source.name)"))
            .accessibilityValue(Text(verbatim: source.level.map(source.word) ?? ""))
            .accessibilityHint(Text("Chooses the model and thinking"))
        }
    }

    /// On Home: the Bot the session is with, by its face.
    struct PhoneBotButton: View {
        let choice: PhoneBotChoice
        @Environment(\.composerButtonSize) private var size
        @Environment(\.phonePanels) private var panels

        var body: some View {
            PhonePanelButton(title: "Bot", width: 240) {
                PhoneBotMenu(choice: choice) { [panels] in panels?.close() }
            } label: {
                AgentAvatar(contact: choice.chosen.withoutActivity, size: size * 0.72, showsStatus: false)
                    .frame(width: size, height: size)
            }
            .accessibilityLabel(Text("Bot: \(choice.chosen.name)"))
            .accessibilityHint(Text("Chooses the Bot, with its tools and permissions, for this session"))
        }
    }

    private struct PhoneBotMenu: View {
        let choice: PhoneBotChoice
        let close: () -> Void

        var body: some View {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(choice.bots) { bot in
                        let isChosen = bot.botID == choice.chosen.botID
                        PhonePanelRow(
                            title: Text(verbatim: bot.name),
                            detail: !isChosen && choice.hasDraft(bot) ? String(localized: "Draft") : nil,
                            isPicked: isChosen
                        ) {
                            if !isChosen { choice.choose(bot) }
                            close()
                        } icon: {
                            AgentAvatar(contact: bot.withoutActivity, size: 28, showsStatus: false)
                                .accessibilityHidden(true)
                        } trailing: {
                            if isChosen { PhonePanelCheck() }
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(CGFloat(choice.bots.count) * PhonePanelMetrics.row + 16, 400))
        }
    }

    /// The sheets and questions the box's model button leads to, on the box itself: the button goes
    /// as the keyboard does, and would take its sheet with it.
    struct PhoneModelPages: ViewModifier {
        let source: PhoneModelSource?
        let picking: ModelPicking
        @Binding var isOpen: Bool

        func body(content: Content) -> some View {
            let shown = content.sheet(isPresented: $isOpen) {
                if let source { PhoneModelSheet(source: source, picking: picking) }
            }
            if case .chat(let thread, _, _)? = source {
                shown.modelPickingAlerts(picking, thread: thread)
            } else {
                shown
            }
        }
    }
#endif
