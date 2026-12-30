#if os(iOS)
    import SwiftUI

    // What asks and what went wrong, on iPhone. The two never look alike: a request is a slip of
    // tinted paper under a heavy rule, its answers set flush into its foot; a problem is open on
    // the page under a short mark, with one thing to press. What you answered is a plain line
    // (`AnsweredApprovalsLine`).

    enum DecisionLook {
        static let inset: CGFloat = 18
        static let paper = Theme.primary.opacity(0.07)
        static let answer = Theme.primary.opacity(0.15)
        static let answerPressed = Theme.primary.opacity(0.28)
        static let rule = Theme.primary.opacity(0.28)
    }

    /// One answer in a slip's foot.
    struct SlipAnswer: Identifiable {
        let id: String
        let title: Text
        /// How far it goes, under its name.
        var reach: String?
        var isMain = false
        var isEnabled = true
        var hint: String?
        let action: () -> Void
    }

    /// Something a Bot needs you to answer.
    struct RequestSlip<Content: View>: View {
        let symbol: String
        var status: LocalizedStringKey = "Needs your answer"
        let title: Text
        /// Why the answers can't be used, or what became of the last one.
        var notice: String?
        let answers: [SlipAnswer]
        @ViewBuilder let content: Content
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Theme.primary.frame(height: 3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 14) {
                    DecisionHeading(symbol: symbol, status: status, title: title, tint: Theme.primary)
                    content
                    if let notice { DecisionNotice(text: notice) }
                }
                .padding(.horizontal, DecisionLook.inset)
                .padding(.top, 16)
                .padding(.bottom, 18)
                AnswerBar(answers: answers)
            }
            .frame(maxWidth: Theme.bubbleWidth, alignment: .leading)
            .background(DecisionLook.paper)
            .clipShape(Self.shape)
            .overlay { if contrast == .increased { Self.shape.stroke(Theme.ink, lineWidth: 1) } }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        }

        private static var shape: UnevenRoundedRectangle {
            UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22, style: .continuous)
        }
    }

    /// A reply that failed, was lost or paused.
    struct ReplyProblemNote<Content: View>: View {
        let symbol: String
        let status: LocalizedStringKey
        let title: Text
        var tint = Theme.danger
        @ViewBuilder let content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                tint.frame(width: 36, height: 3).accessibilityHidden(true)
                DecisionHeading(symbol: symbol, status: status, title: title, tint: tint)
                content
            }
            .padding(.vertical, 8)
            .frame(maxWidth: Theme.bubbleWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        }
    }

    struct DecisionHeading: View {
        let symbol: String
        let status: LocalizedStringKey
        let title: Text
        let tint: Color
        var size: CGFloat = 23

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: symbol).accessibilityHidden(true)
                    Text(status)
                }
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(tint)
                title
                    .scaledFont(size: size, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                    .naturalTextDirection()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }

    /// A sentence in a request or problem, from the side it reads from.
    struct DecisionText: View {
        let text: String
        var isQuiet = false

        var body: some View {
            Text(verbatim: text)
                .scaledFont(size: isQuiet ? 15 : 17)
                .foregroundStyle(isQuiet ? Theme.secondaryInk : Theme.ink)
                .naturalTextDirection()
                .fixedSize(horizontal: false, vertical: true)
                .mirrored(TextDirection.of(text) == .rightToLeft)
        }
    }

    struct DecisionNotice: View {
        let text: String

        var body: some View {
            Text(verbatim: text)
                .scaledFont(size: 15, weight: .medium)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A command, path or address as it is: always left to right, off a rule. Cut in the middle,
    /// so neither how it starts nor how it ends is hidden.
    struct ExactWords: View {
        let text: String
        var lines: Int?

        var body: some View {
            Text(verbatim: text)
                .scaledFont(size: 15, design: .monospaced)
                .foregroundStyle(Theme.ink)
                .lineLimit(lines)
                .truncationMode(.middle)
                .writingDirection(strategy: .layoutBased)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Theme.primary.frame(width: 2).accessibilityHidden(true) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, .leftToRight)
        }
    }

    /// A slip's answers, side by side across its foot; one over the other at the largest text sizes.
    struct AnswerBar: View {
        let answers: [SlipAnswer]
        @Environment(\.dynamicTypeSize) private var typeSize
        @State private var shownAt: ContinuousClock.Instant?
        @State private var ready = false

        var body: some View {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(spacing: 0) { buttons(answers.reversed()) }
                } else {
                    HStack(spacing: 0) { buttons(answers) }.fixedSize(horizontal: false, vertical: true)
                }
            }
            .task {
                ready = false
                shownAt = .now
                do { try await Task.sleep(for: AnswerPace.pause) } catch { return }
                ready = true
            }
            .onDisappear { ready = false }
        }

        private func buttons(_ answers: [SlipAnswer]) -> some View {
            ForEach(answers) { answer in
                Button {
                    if AnswerPace.shared.accepts(shownAt: shownAt) { answer.action() }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        answer.title.scaledFont(size: 17, weight: .semibold)
                        if let reach = answer.reach {
                            Text(verbatim: reach).scaledFont(size: 13).opacity(0.85)
                        }
                    }
                    .multilineTextAlignment(.leading)
                }
                .buttonStyle(SlipAnswerStyle(isMain: answer.isMain))
                .disabled(!answer.isEnabled || !ready)
                .accessibilityHint(Text(verbatim: answer.hint ?? ""))
            }
        }
    }

    private struct SlipAnswerStyle: ButtonStyle {
        let isMain: Bool
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(isMain ? Theme.primaryInk : Theme.ink)
                .opacity(isEnabled ? 1 : 0.5)
                .padding(.horizontal, DecisionLook.inset)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity, alignment: .leading)
                .background(fill(configuration.isPressed))
                .contentShape(Rectangle())
                .animation(configuration.isPressed ? nil : .easeOut(duration: 0.18), value: configuration.isPressed)
        }

        private func fill(_ isPressed: Bool) -> Color {
            guard isMain else { return isPressed ? DecisionLook.answerPressed : DecisionLook.answer }
            return Theme.primary.opacity(!isEnabled ? 0.45 : isPressed ? 0.8 : 1)
        }
    }

    /// A ruled line that opens something, the whole of it answering a tap.
    struct RuledLine: View {
        let title: Text
        var detail: String?
        var symbol = "chevron.forward"
        var tint = Theme.ink
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        title.scaledFont(size: 16, weight: .medium).foregroundStyle(tint)
                        if let detail {
                            Text(verbatim: detail).scaledFont(size: 14).foregroundStyle(Theme.secondaryInk)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: symbol)
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.primary)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 10)
                .frame(minHeight: 48)
                .overlay(alignment: .top) { DecisionLook.rule.frame(height: 1) }
            }
            .buttonStyle(.clickable)
        }
    }

    /// Words that act, with a finger's room round them.
    struct WordActionStyle: ButtonStyle {
        var tint = Theme.ink
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(tint)
                .multilineTextAlignment(.leading)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.55 : 1)
        }
    }

    /// The one thing to do about a problem: a solid bar with its words at the start and what it
    /// does at the end.
    private struct MainActionStyle: ButtonStyle {
        let symbol: String?
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 12) {
                configuration.label.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            }
            .scaledFont(size: 17, weight: .semibold)
            .foregroundStyle(Theme.primaryInk)
            .padding(.horizontal, DecisionLook.inset)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(
                Theme.primary.opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.8 : 1),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .contentShape(Rectangle())
            .animation(configuration.isPressed ? nil : .easeOut(duration: 0.18), value: configuration.isPressed)
        }
    }

    /// Two or more word actions, on one line where they fit.
    struct WordActions<Content: View>: View {
        @ViewBuilder let content: Content

        var body: some View {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { content }
                VStack(alignment: .leading, spacing: 0) { content }
            }
        }
    }

    /// A line that opens onto more under it; its chevron turns as it does.
    struct UnfoldingLine<Content: View>: View {
        let title: Text
        var tint = Theme.ink
        @ViewBuilder let content: Content
        @State private var isOpen = false
        @State private var reveals = false
        @Environment(\.foldReveal) private var foldReveal
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    isOpen.toggle()
                    reveals = isOpen && foldReveal != nil
                } label: {
                    HStack(spacing: 8) {
                        title
                        Image(systemName: "chevron.down")
                            .scaledFont(size: 12, weight: .bold)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                }
                .wordAction(tint: tint)
                .accessibilityValue(isOpen ? Text("Expanded") : Text("Collapsed"))
                if isOpen { content.transition(.opacity) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .revealsInConversation($reveals)
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: isOpen)
        }
    }

    extension View {
        func mainAction(symbol: String? = nil) -> some View { buttonStyle(MainActionStyle(symbol: symbol)) }
        func wordAction(tint: Color = Theme.ink) -> some View { buttonStyle(WordActionStyle(tint: tint)) }
    }
#endif
