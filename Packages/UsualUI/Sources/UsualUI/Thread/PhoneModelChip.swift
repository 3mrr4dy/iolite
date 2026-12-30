#if os(iOS)
    import HermesKit
    import SwiftUI

    /// The model answering, on the message box's row of buttons while you write: a new session's with
    /// its thinking level, or the one a chat runs on. Tapped, it opens the sheet that chooses both. Set
    /// as words on the paper, not a capsule.
    struct PhoneModelChip: View {
        enum Source {
            /// The Bot's model as the roster has it, until its catalog is read.
            case start(StartSettings, saved: String?, open: () -> Void)
            /// `open` always works: where the model can't be switched, the sheet says why.
            case chat(ChatThread, ChatModel, open: () -> Void)
            /// The chat hasn't said which it runs on yet.
            case waiting(saved: String?)
        }

        let source: Source
        /// A session being started keeps the model it was given.
        var isFixed = false

        /// New Session's box keeps its row of buttons with nothing typed: the model is part of what
        /// you're about to start. A chat's rests as one line.
        var staysOpen: Bool {
            if case .start = source { true } else { false }
        }

        var body: some View {
            switch source {
            case .start(let settings, let saved, let open):
                words(
                    (settings.model?.name ?? saved).map(ModelControls.short) ?? String(localized: "Model"),
                    level: settings.reasoning.map { settings.label(of: $0) ?? ModelControls.name(of: $0) },
                    isOff: settings.reasoning == .off,
                    hint: Text("Chooses the model and thinking for this session"),
                    open: isFixed ? nil : open)
            case .chat(let thread, let model, let open):
                let level = model.reasoning == nil ? nil : thread.shownReasoning(model)
                words(
                    ModelControls.short(model.name),
                    level: level.map { thread.reasoningLabel(of: $0, for: model) ?? ModelControls.name(of: $0) },
                    isOff: level == .off,
                    hint: thread.modelSwitchUnavailable.map { Text(verbatim: $0) }
                        ?? Text("Chooses this chat's model and thinking"),
                    open: isFixed ? nil : open)
            case .waiting(let saved):
                // Nothing to press yet: plain words, rather than a button that's off.
                if let saved { words(ModelControls.short(saved), level: nil, isOff: false, hint: nil, open: nil) }
            }
        }

        @ViewBuilder private func words(
            _ name: String, level: String?, isOff: Bool, hint: Text?, open: (() -> Void)?
        ) -> some View {
            // "Off" beside a model's name would say the model is.
            let level = isOff ? String(localized: "No thinking") : level
            let value = level.map { isOff ? Text(verbatim: $0) : Text("Thinking: \($0)") } ?? Text(verbatim: "")
            if let open {
                Button(action: open) { label(name, level: level, opens: true) }
                    .buttonStyle(.clickable)
                    .accessibilityLabel(Text("Model: \(name)"))
                    .accessibilityValue(value)
                    .accessibilityHint(hint ?? Text(verbatim: ""))
            } else {
                label(name, level: level, opens: false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Model: \(name)"))
                    .accessibilityValue(value)
            }
        }

        private func label(_ name: String, level: String?, opens: Bool) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: name)
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(opens ? Theme.ink : Theme.secondaryInk)
                    .truncationMode(.middle)
                if let level {
                    Text(verbatim: level)
                        .scaledFont(size: 15)
                        .foregroundStyle(Theme.secondaryInk)
                        .layoutPriority(1)
                }
                if opens {
                    Image(systemName: "chevron.up")
                        .scaledFont(size: 10, weight: .bold)
                        .foregroundStyle(Theme.ink)
                        .accessibilityHidden(true)
                }
            }
            .lineLimit(1)
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.15), value: name)
            .animation(.easeOut(duration: 0.15), value: level)
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    extension EnvironmentValues {
        /// New Session's, for the message box: a chat's box makes its own from the chat.
        @Entry var phoneModelChip: PhoneModelChip?
    }
#endif
