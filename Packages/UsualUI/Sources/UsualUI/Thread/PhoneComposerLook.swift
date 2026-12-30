#if os(iOS)
    import SwiftUI

    /// The sizes iPhone's message box is drawn to: a sheet of paper whose corner follows its keys'.
    enum PhoneComposerMetrics {
        static let key: CGFloat = 40
        static let keyRadius: CGFloat = 14
        static let inset: CGFloat = 6
        static let paperRadius: CGFloat = keyRadius + inset
        /// Between the text and the paper's edge, past `inset`: the words start over the `+`'s left edge.
        static let textIndent: CGFloat = 12
    }

    /// iPhone's message box: solid paper with one drawn edge, and the edge says what the box is doing.
    /// No glass, so nothing scrolling under it shows through the words you're writing.
    struct PhoneComposerPaper: View {
        enum Phase: Equatable {
            case rest, writing
            /// The microphone is on, for dictation or a voice note.
            case listening
            /// A held mic the finger slid off: letting go drops the words.
            case discarding
        }

        let phase: Phase
        @Environment(\.colorScheme) private var scheme
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: PhoneComposerMetrics.paperRadius, style: .continuous)
            shape
                .fill(Theme.surface)
                .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.07), radius: 14, y: 4)
                .overlay { shape.strokeBorder(edge, lineWidth: phase == .rest ? 1 : 1.5) }
                // Colour only, so there's nothing for Reduce Motion to take out.
                .animation(.easeOut(duration: 0.15), value: phase)
        }

        private var edge: Color {
            switch phase {
            case .rest: Theme.ink.opacity(contrast == .increased ? 0.6 : 0.2)
            case .writing: Theme.ink.opacity(contrast == .increased ? 1 : 0.6)
            case .listening: Theme.primary
            case .discarding: Theme.needsYouInk
            }
        }
    }

    /// A key in iPhone's message box. Only what acts on the message is filled; the rest are ink on the
    /// paper. A filled key that can't act yet is an outline, not a faded copy of itself.
    struct PhoneKeyStyle: ButtonStyle {
        var fill: Color?
        var inset = ComposerGlass.inset

        func makeBody(configuration: Configuration) -> some View {
            Key(configuration: configuration, fill: fill, inset: inset)
        }

        private struct Key: View {
            let configuration: Configuration
            let fill: Color?
            let inset: CGFloat
            @Environment(\.isEnabled) private var isEnabled
            @Environment(\.accessibilityReduceMotion) private var reduceMotion

            var body: some View {
                let shape = RoundedRectangle(cornerRadius: PhoneComposerMetrics.keyRadius, style: .continuous)
                let pressed = configuration.isPressed
                configuration.label
                    .padding(inset)
                    .background {
                        if let fill, isEnabled {
                            shape.fill(fill)
                        } else if fill != nil {
                            shape.strokeBorder(Theme.ink.opacity(0.3), lineWidth: 1.5)
                        } else {
                            shape.fill(Theme.ink.opacity(pressed ? 0.1 : 0))
                        }
                    }
                    .contentShape(FingerArea())
                    .opacity(fill == nil && !isEnabled ? 0.4 : fill != nil && pressed ? 0.8 : 1)
                    .scaleEffect(pressed && !reduceMotion ? 0.92 : 1)
                    // At once under the finger, and easing as it lifts.
                    .animation(pressed ? nil : .easeOut(duration: 0.2), value: pressed)
            }
        }
    }

    /// Stop with its name, on the buttons' row while your words have Send's corner: a reply can be
    /// stopped without deleting what you were typing.
    struct PhoneStopWord: View {
        let label: String
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: 7) {
                    Image(systemName: "stop.fill").scaledFont(size: 12, weight: .bold)
                    Text("Stop").scaledFont(size: 15, weight: .semibold)
                }
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.clickable)
            .accessibilityLabel(Text(verbatim: label))
        }
    }

    /// Why Send can't go, under words that are waiting on it. It waits a moment itself: most of these
    /// are over before you'd have read it.
    struct PhoneSendWait: View {
        let reason: String?
        @State private var shown: String?

        var body: some View {
            Group {
                if let shown {
                    Text(verbatim: shown)
                        .scaledFont(size: 13)
                        .foregroundStyle(Theme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, PhoneComposerMetrics.textIndent)
                        .padding(.bottom, 6)
                }
            }
            .task(id: reason) {
                guard let reason else {
                    shown = nil
                    return
                }
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled else { return }
                shown = reason
                AccessibilityNotification.Announcement(reason).post()
            }
        }
    }
#endif
