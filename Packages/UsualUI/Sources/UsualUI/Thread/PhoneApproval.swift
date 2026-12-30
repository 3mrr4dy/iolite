#if os(iOS)
    import HermesKit
    import SwiftUI

    /// An approval on iPhone. The oldest waiting is open, with its answers; the ones behind it are
    /// a line each, so there's one decision at a time and none out of sight. The whole request and
    /// the wider allows are a sheet away, its answers in the same place.
    struct PhoneApproval: View {
        let approval: ApprovalPrompt
        let agentName: String
        let isNext: Bool
        let advanced: Bool
        var settings: (() -> Void)?
        var declineAndStop: (() -> Void)?
        let answer: (ApprovalPrompt.Choice) -> Void

        private enum Delivery { case waiting, sending, unsent }

        @State private var delivery = Delivery.waiting
        @State private var reviews = false
        /// Opens another sheet, so it waits for this one to go.
        @State private var afterReview: (() -> Void)?
        @Environment(\.conversationSight) private var sight
        @Environment(\.gatewayOnline) private var isOnline
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                if isNext { slip } else { behind }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: isNext)
            .sheet(isPresented: $reviews) {
                afterReview?()
                afterReview = nil
            } content: {
                ApprovalReview(
                    approval: approval, agentName: agentName, question: question, symbol: symbol, notice: notice,
                    canAnswer: canAnswer, declineAndStop: declineAndStop.map { stop in { send(stop) } },
                    settings: settings.map { open in
                        {
                            afterReview = open
                            reviews = false
                        }
                    }
                ) { choice in send { answer(choice) } }
            }
            .task(id: delivery) {
                // An answer that goes takes the card with it. Still here, there was no link to send
                // it on, and the request waits as before.
                guard delivery == .sending else { return }
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                delivery = .unsent
                if sight.isShown { AccessibilityNotification.Announcement(Self.unsent).post() }
            }
            .onChange(of: sight.isShown) { if !sight.isShown { reviews = false } }
        }

        private var slip: some View {
            let words = approval.plainDescription
            let showsCommand = approval.kind != .command || advanced || words.isEmpty
            return RequestSlip(
                symbol: symbol, title: Text(verbatim: question), notice: notice,
                answers: SlipAnswer.approval(approval, agentName: agentName, canAnswer: canAnswer) { choice in
                    send { answer(choice) }
                }
            ) {
                if !words.isEmpty { DecisionText(text: words) }
                if showsCommand { ExactWords(text: approval.command, lines: approval.kind == .command ? 8 : nil) }
                if let details = DecisionWords.details(
                    approval.kind, showsCommand: showsCommand, hasMoreChoices: hasMoreChoices)
                {
                    RuledLine(title: Text(verbatim: details), symbol: "chevron.up") { reviews = true }
                        .padding(.bottom, -10)
                }
            }
        }

        private var behind: some View {
            VStack(alignment: .leading, spacing: 0) {
                RuledLine(
                    title: Text(verbatim: question), detail: String(localized: "Also waiting for you"),
                    symbol: "chevron.up"
                ) { reviews = true }
                if let notice { DecisionNotice(text: notice).padding(.bottom, 10) }
            }
        }

        private func send(_ deliver: () -> Void) {
            reviews = false
            delivery = .sending
            deliver()
        }

        private static var unsent: String {
            String(localized: "Your answer wasn't sent. Try again once you're connected.")
        }

        private var notice: String? {
            if !isOnline { return String(localized: "You're offline. Answer once it reconnects.") }
            return switch delivery {
            case .waiting: nil
            case .sending: String(localized: "Sending your answer…")
            case .unsent: Self.unsent
            }
        }

        private var canAnswer: Bool { isOnline && delivery != .sending }
        private var question: String { DecisionWords.question(approval.kind, agentName: agentName) }
        private var hasMoreChoices: Bool {
            settings != nil || declineAndStop != nil || approval.choices.contains { $0 == .session || $0 == .always }
        }

        private var symbol: String { ApprovalCard.symbol(approval.kind) }
    }

    extension SlipAnswer {
        /// Don't Allow and Allow Once, where the gateway offers it.
        @MainActor static func approval(
            _ approval: ApprovalPrompt, agentName: String, canAnswer: Bool,
            answer: @escaping (ApprovalPrompt.Choice) -> Void
        ) -> [SlipAnswer] {
            [ApprovalPrompt.Choice.deny, .once].filter(approval.choices.contains).map { choice in
                SlipAnswer(
                    id: choice.rawValue, title: Text(ApprovalCard.title(choice)),
                    reach: DecisionWords.reach(choice, approval.kind), isMain: choice == .once, isEnabled: canAnswer,
                    hint: ApprovalCard.explanation(choice, for: approval.kind, agentName: agentName)
                ) { answer(choice) }
            }
        }
    }

    /// The whole request: what it is word for word, every answer and how far each goes. Closing it
    /// answers nothing.
    private struct ApprovalReview: View {
        let approval: ApprovalPrompt
        let agentName: String
        let question: String
        let symbol: String
        let notice: String?
        let canAnswer: Bool
        let declineAndStop: (() -> Void)?
        let settings: (() -> Void)?
        let answer: (ApprovalPrompt.Choice) -> Void
        @State private var confirmsRule = false
        @State private var copied = false
        @State private var shownAt: ContinuousClock.Instant?
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        Button("Decide Later") { dismiss() }
                            .wordAction(tint: Theme.primary)
                            .accessibilityHint(Text("Closes this. The request stays in the chat."))
                        DecisionHeading(
                            symbol: symbol, status: "Needs your answer", title: Text(verbatim: question),
                            tint: Theme.primary, size: 28)
                        if !approval.plainDescription.isEmpty { DecisionText(text: approval.plainDescription) }
                    }
                    exact
                    wider
                    rest
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    if let notice { DecisionNotice(text: notice) }
                    AnswerBar(
                        answers: SlipAnswer.approval(
                            approval, agentName: agentName, canAnswer: canAnswer, answer: answer)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Theme.pane)
            }
            .presentationDetents([.fraction(0.75), .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Theme.pane)
            .onAppear { shownAt = .now }
            .confirmationDialog("Always allow this?", isPresented: $confirmsRule, titleVisibility: .visible) {
                Button("Always Allow", role: .destructive) { answer(.always) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(verbatim: approval.command + "\n" + explanation(.always))
            }
        }

        private var exact: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    heading(exactTitle)
                    Spacer(minLength: 12)
                    Button(copied ? "Copied" : "Copy") {
                        ReportPasteboard.copy(approval.command)
                        copied = true
                    }
                    .wordAction(tint: Theme.primary)
                }
                ExactWords(text: approval.command)
                // Hermes's own reason, where the plain words put it another way.
                if !approval.description.isEmpty,
                    approval.description.caseInsensitiveCompare(approval.plainDescription) != .orderedSame
                {
                    DecisionText(text: approval.description, isQuiet: true)
                }
            }
        }

        @ViewBuilder private var wider: some View {
            let choices = [ApprovalPrompt.Choice.session, .always].filter(approval.choices.contains)
            if !choices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    heading("Allow more than this once")
                    ForEach(choices, id: \.self) { choice in
                        RuledLine(
                            title: Text(ApprovalCard.title(choice)), detail: explanation(choice),
                            symbol: choice == .always ? "infinity" : "bubble"
                        ) {
                            guard AnswerPace.shared.accepts(shownAt: shownAt) else { return }
                            if choice == .always { confirmsRule = true } else { answer(choice) }
                        }
                    }
                }
                .disabled(!canAnswer)
            }
        }

        @ViewBuilder private var rest: some View {
            if declineAndStop != nil || settings != nil {
                VStack(alignment: .leading, spacing: 0) {
                    if let declineAndStop, approval.choices.contains(.deny) {
                        RuledLine(
                            title: Text("Deny and Stop"), detail: String(localized: "Ends the reply too."),
                            symbol: "stop.fill", tint: Theme.danger
                        ) {
                            if AnswerPace.shared.accepts(shownAt: shownAt) { declineAndStop() }
                        }
                        .disabled(!canAnswer)
                    }
                    if let settings {
                        RuledLine(title: Text("Approval Settings"), symbol: "slider.horizontal.3", action: settings)
                    }
                }
            }
        }

        private func heading(_ title: LocalizedStringKey) -> some View {
            Text(title)
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
        }

        private var exactTitle: LocalizedStringKey {
            switch approval.kind {
            case .command: "Exact command"
            case .folder: "Folder"
            case .site: "Site"
            }
        }

        private func explanation(_ choice: ApprovalPrompt.Choice) -> String {
            ApprovalCard.explanation(choice, for: approval.kind, agentName: agentName)
        }
    }
#endif
