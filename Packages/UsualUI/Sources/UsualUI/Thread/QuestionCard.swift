import HermesKit
import SwiftUI

/// The agent's questions, answered in the chat: pick a suggestion or type your own answer.
///
/// One question with one answer takes Grok's lighter card: a choice answers at once, ✕ skips, and
/// the message box below answers in your own words. Anything more keeps a form with Send.
struct QuestionCard: View {
    let prompt: ClarifyPrompt
    let agentName: String
    let answer: ([String: [String]]) -> Void
    let skip: () -> Void
    /// The message box answers this question, so the card needs no field or Send.
    var answersFromBox = false

    @Environment(\.messageTextSize) private var messageSize
    @ScaledSize(relativeTo: .body) private var scaledChip: CGFloat = 24
    @State private var picked: [String: [String]] = [:]
    @State private var typed: [String: String] = [:]
    #if os(iOS)
        @State private var shownAt: ContinuousClock.Instant?
    #endif

    var body: some View {
        #if os(iOS)
            slip
        #else
            if answersFromBox, let question = prompt.questions.first {
                light(question)
            } else {
                form
            }
        #endif
    }

    #if os(iOS)
        /// One question is the slip's heading; several each head their own answers.
        private var slip: some View {
            let only = prompt.questions.count == 1 ? prompt.questions.first : nil
            let name = DecisionWords.isolated(agentName)
            let skips = SlipAnswer(
                id: "skip", title: Text("Skip"), reach: String(localized: "Goes on without it"), action: skip)
            let sends = SlipAnswer(id: "send", title: Text("Send"), isMain: true, isEnabled: isComplete) {
                answer(answers)
            }
            return RequestSlip(
                symbol: "questionmark", status: "\(name) asks",
                title: Text(verbatim: only?.text ?? String(localized: "A few questions")),
                answers: answersFromBox ? [skips] : [skips, sends]
            ) {
                ForEach(prompt.questions) { question in
                    VStack(alignment: .leading, spacing: 10) {
                        if only == nil {
                            DecisionText(text: question.text)
                                .fontWeight(.semibold)
                                .accessibilityAddTraits(.isHeader)
                        }
                        choices(of: question)
                        if !answersFromBox { ownAnswer(to: question) }
                    }
                }
                if answersFromBox {
                    DecisionText(
                        text: only?.choices.isEmpty == false
                            ? String(localized: "Or answer in the chat below")
                            : String(localized: "Answer in the chat below"),
                        isQuiet: true)
                }
            }
        }

        private func choices(of question: ClarifyPrompt.Question) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(question.choices.enumerated()), id: \.element) { index, choice in
                    let isPicked = picked[question.id, default: []].contains(choice)
                    Button {
                        if answersFromBox {
                            guard AnswerPace.shared.accepts(shownAt: shownAt) else { return }
                            answer([question.id: [choice]])
                        } else {
                            toggle(choice, in: question)
                        }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text(verbatim: Self.marker(index))
                                .scaledFont(size: 15, weight: .bold)
                                .foregroundStyle(Theme.primary)
                                .accessibilityHidden(true)
                            Text(verbatim: choice)
                                .scaledFont(size: 17, weight: isPicked ? .semibold : .regular)
                                .foregroundStyle(Theme.ink)
                                .naturalTextDirection()
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if isPicked {
                                Image(systemName: "checkmark")
                                    .scaledFont(size: 15, weight: .bold)
                                    .foregroundStyle(Theme.primary)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.vertical, 13)
                        .frame(minHeight: 50)
                        .overlay(alignment: .top) { DecisionLook.rule.frame(height: 1) }
                        .mirrored(TextDirection.of(choice) == .rightToLeft)
                    }
                    .buttonStyle(.clickable)
                    .accessibilityAddTraits(isPicked ? .isSelected : [])
                }
            }
            .onAppear { shownAt = .now }
        }
    #endif

    private func light(_ question: ClarifyPrompt.Question) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    title(question)
                    Spacer(minLength: 0)
                    Button(action: skip) {
                        Image(systemName: "xmark")
                            .zoomedFrame(width: 28, height: 28)
                            .contentShape(Rectangle())
                            .touchTarget(width: 28, height: 28)
                    }
                    .statusIcon(side: 28)
                    .accessibilityLabel(Text("Skip the question"))
                    .tip("Skip")
                }
                ForEach(Array(question.choices.enumerated()), id: \.element) { index, choice in
                    choiceButton(index, choice, isPicked: false) { answer([question.id: [choice]]) }
                }
            }
            .cardSurface()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("\(agentName) has a question"))
            Text("Or answer in the chat below")
                .scaledFont(size: 13)
                .foregroundStyle(Theme.secondaryInk)
                .padding(.leading, 14)
        }
    }

    #if os(macOS)
        private static let titleWeight = Font.Weight.medium
    #else
        private static let titleWeight = Font.Weight.semibold
    #endif

    private func title(_ question: ClarifyPrompt.Question) -> some View {
        Text(question.text)
            .font(.system(size: messageSize, weight: Self.titleWeight))
            .foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func choiceButton(
        _ index: Int, _ choice: String, isPicked: Bool, action: @escaping () -> Void
    ) -> some View {
        // A full-width row per choice, its letter leading, as a list of options.
        Button(action: action) {
            HStack(spacing: 10) {
                letterChip(index, isPicked: isPicked)
                Text(choice)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: messageSize))
        }
        .choiceButton(isPicked: isPicked)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(prompt.questions) { question in
                questionView(question)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Skip", action: skip)
                    .cardButton()
                Button("Send") { answer(answers) }
                    .cardButton(prominent: true)
                    .disabled(!isComplete)
            }
        }
        .cardSurface()
        .accessibilityLabel(
            Text(prompt.questions.count == 1 ? "\(agentName) has a question" : "\(agentName) has some questions"))
    }

    private func questionView(_ question: ClarifyPrompt.Question) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            title(question)
            ForEach(Array(question.choices.enumerated()), id: \.element) { index, choice in
                let isPicked = picked[question.id, default: []].contains(choice)
                choiceButton(index, choice, isPicked: isPicked) { toggle(choice, in: question) }
            }
            ownAnswer(to: question)
        }
    }

    #if os(iOS)
        private static let fieldSize: CGFloat = 17
    #else
        private static let fieldSize: CGFloat = 14
    #endif

    private func ownAnswer(to question: ClarifyPrompt.Question) -> some View {
        TextField(
            question.choices.isEmpty ? "Your answer" : "Or type your own answer",
            text: Binding(
                get: { typed[question.id, default: ""] },
                set: { typed[question.id] = $0 }), axis: .vertical
        )
        .textInputTint()
        .scaledFont(size: Self.fieldSize)
        .lineLimit(1...4)
        .cardField()
    }

    private static func marker(_ index: Int) -> String {
        index < 26 ? String(UnicodeScalar(UInt8(65 + index))) : "\(index + 1)"
    }

    #if os(macOS)
        private static let chipFill = AnyShapeStyle(Theme.ink.opacity(0.08))
    #else
        private static let chipFill = AnyShapeStyle(.background)
    #endif

    /// Grows with the text beside it, but stays a badge.
    private var chipSize: CGFloat { min(scaledChip, 40) }

    /// A, B, C… for a choice, filled when it's picked. Past Z, the number. Round, as a list
    /// marker: an outlined square read as a key to press, and typing a letter mustn't answer
    /// (your own answer in the box can start with one).
    private func letterChip(_ index: Int, isPicked: Bool) -> some View {
        Text(verbatim: Self.marker(index))
            .font(.system(size: chipSize / 2, weight: .semibold))
            .foregroundStyle(isPicked ? Theme.primaryInk : Theme.secondaryInk)
            .frame(width: chipSize, height: chipSize)
            .background(isPicked ? AnyShapeStyle(Theme.primary) : Self.chipFill, in: Circle())
            .accessibilityHidden(true)
    }

    private func toggle(_ choice: String, in question: ClarifyPrompt.Question) {
        var current = picked[question.id, default: []]
        if let index = current.firstIndex(of: choice) {
            current.remove(at: index)
        } else {
            current = question.allowsMultiple ? current + [choice] : [choice]
            if !question.allowsMultiple { typed[question.id] = "" }
        }
        picked[question.id] = current
    }

    /// Typed text replaces a single choice and adds to multiple ones.
    private var answers: [String: [String]] {
        var result: [String: [String]] = [:]
        for question in prompt.questions {
            let own = typed[question.id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            let chosen = picked[question.id, default: []]
            if own.isEmpty {
                result[question.id] = chosen
            } else {
                result[question.id] = question.allowsMultiple ? chosen + [own] : [own]
            }
        }
        return result
    }

    private var isComplete: Bool {
        prompt.questions.allSatisfy { !(answers[$0.id] ?? []).isEmpty }
    }
}

extension View {
    @ViewBuilder fileprivate func choiceButton(isPicked: Bool) -> some View {
        #if os(macOS)
            buttonStyle(DesktopChoiceStyle(isPicked: isPicked))
                .desktopFocusRing(in: DesktopChoiceStyle.shape, inside: true)
        #else
            self
        #endif
    }
}
