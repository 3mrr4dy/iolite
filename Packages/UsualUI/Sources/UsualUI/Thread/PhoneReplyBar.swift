#if os(iOS)
    import SwiftUI

    /// Under the newest reply, the things you do next, by name: copy it, hear it, ask again, or
    /// open the rest. Words where they fit, icons alone where they don't (a small phone, large type).
    struct PhoneReplyBar: View {
        let canRead: Bool
        let isReading: Bool
        let canRetry: Bool
        let retryUnavailable: Bool
        let copy: () -> Void
        let readAloud: () -> Void
        let retry: () -> Void
        /// Back to a long reply's first line.
        var toStart: (() -> Void)?
        let more: () -> Void
        @State private var copies = 0
        @State private var copied = false

        /// The room it takes in the conversation. Its buttons reach past it to a finger's 44 pt.
        static let height: CGFloat = 36

        var body: some View {
            ViewThatFits(in: .horizontal) {
                row(named: true)
                row(named: false)
            }
            .foregroundStyle(Theme.ink)
            .sensoryFeedback(.success, trigger: copies)
            .task(id: copies) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.6))
                if !Task.isCancelled { copied = false }
            }
        }

        private func row(named: Bool) -> some View {
            HStack(spacing: named ? 18 : 0) {
                button(copied ? "checkmark" : "square.on.square", copied ? "Copied" : "Copy", widest: "Copied", named) {
                    copy()
                    copies += 1
                    copied = true
                }
                if canRead {
                    button(
                        isReading ? "stop" : "speaker.wave.2", isReading ? "Stop" : "Listen", widest: "Listen",
                        spoken: isReading ? "Stop Reading" : "Read Aloud", named, action: readAloud)
                }
                if canRetry {
                    button("arrow.clockwise", "Retry", widest: "Retry", spoken: "Try Again", named, action: retry)
                        .disabled(retryUnavailable)
                }
                if let toStart {
                    PhoneIconButton(symbol: "arrow.up.to.line", name: "Go to Start of Reply", action: toStart)
                }
                PhoneIconButton(symbol: "ellipsis", name: "More", action: more)
            }
            // Bare icons sit in the middle of their 44 pt; the first still starts at the words' edge.
            .padding(.leading, named ? 0 : -PhoneIconButton.inset)
        }

        /// `widest` keeps a button's width as its word changes, so its neighbours stay put.
        @ViewBuilder private func button(
            _ symbol: String, _ word: LocalizedStringKey, widest: LocalizedStringKey,
            spoken: LocalizedStringKey? = nil, _ named: Bool, action: @escaping () -> Void
        ) -> some View {
            if named {
                Button(action: action) {
                    HStack(spacing: 6) {
                        Image(systemName: symbol)
                            .contentTransition(.symbolEffect(.replace))
                            .scaledFont(size: 14, weight: .semibold)
                            .frame(minWidth: 18)
                        ZStack(alignment: .leading) {
                            Text(widest).hidden()
                            Text(word)
                        }
                        .scaledFont(size: 14, weight: .semibold)
                        .lineLimit(1)
                    }
                    .fixedSize()
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhoneIconPress())
                .padding(.vertical, (Self.height - 44) / 2)
                .accessibilityLabel(Text(spoken ?? word))
            } else {
                PhoneIconButton(symbol: symbol, name: spoken ?? word, action: action)
            }
        }
    }

    /// One icon with a finger's room round it.
    struct PhoneIconButton: View {
        let symbol: String
        let name: LocalizedStringKey
        let action: () -> Void

        /// From the button's edge to its icon.
        static let inset: CGFloat = 13

        var body: some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .contentTransition(.symbolEffect(.replace))
                    .zoomedFont(size: 16, weight: .semibold)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhoneIconPress())
            .padding(.vertical, (PhoneReplyBar.height - 44) / 2)
            .accessibilityLabel(Text(name))
        }
    }

    /// Under an older reply: everything you can do with it, behind one quiet •••.
    struct PhoneMoreButton: View {
        /// When it was said, for VoiceOver: the menu shows it.
        let time: String?
        let action: () -> Void

        var body: some View {
            PhoneIconButton(symbol: "ellipsis", name: "More", action: action)
                .foregroundStyle(Theme.secondaryInk)
                .padding(.leading, -PhoneIconButton.inset)
                .accessibilityValue(Text(verbatim: time ?? ""))
        }
    }

    /// What a reply took, in words: "Used 3 tools", or the one it used. A tap lists them.
    struct PhoneWorkSummary: View {
        let tools: ReplyTools
        @State private var isOpen = false

        var body: some View {
            Button {
                isOpen = true
            } label: {
                HStack(spacing: 6) {
                    if tools.failed > 0 {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.danger)
                    }
                    Text(verbatim: tools.label).lineLimit(1, accessibility: 2)
                    Image(systemName: "chevron.forward")
                        .scaledFont(size: 10, weight: .bold)
                        .accessibilityHidden(true)
                }
                .scaledFont(size: 14, weight: .medium)
                .foregroundStyle(Theme.secondaryInk)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhoneIconPress())
            .padding(.vertical, (PhoneReplyBar.height - 44) / 2)
            .accessibilityLabel(Text(verbatim: tools.label))
            .accessibilityHint(Text("Shows the tools used"))
            .sheet(isPresented: $isOpen) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("What was done")
                            .scaledFont(size: 22, weight: .bold)
                            .accessibilityAddTraits(.isHeader)
                        ReplyToolsRows(tools: tools)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // A list that opens in here doesn't scroll the conversation behind it.
                .environment(\.foldReveal, nil)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.pane)
            }
        }
    }
#endif
