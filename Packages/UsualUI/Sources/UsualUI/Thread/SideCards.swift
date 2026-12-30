import HermesKit
import SwiftUI

#if os(iOS)
    /// Secondary work never pushes a long answer over the conversation. Closing the sheet keeps the
    /// answer available. The separate dismiss action removes it.
    struct SideQuestionCard: View {
        let question: SideQuestion
        let dismiss: () -> Void
        @State private var readsAnswer = false

        var body: some View {
            HStack(spacing: 0) {
                Button {
                    readsAnswer = true
                } label: {
                    HStack(spacing: 10) {
                        status
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.subheadline.weight(.semibold))
                            Text(verbatim: question.question).font(.footnote)
                                .foregroundStyle(Theme.secondaryInk).lineLimit(1, accessibility: 2)
                                .naturalTextDirection()
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").font(.caption.weight(.medium))
                            .foregroundStyle(Theme.secondaryInk)
                    }
                    .padding(.leading, 14)
                    .padding(.vertical, 8)
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Read the side question and its answer")
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.footnote.weight(.medium))
                        .frame(width: 44, height: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Dismiss the side question")
            }
            .foregroundStyle(Theme.ink)
            .buttonStyle(.clickable)
            .background(Theme.surface, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border).allowsHitTesting(false) }
            .sheet(isPresented: $readsAnswer) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            Text(verbatim: question.question).font(.title3.weight(.semibold)).naturalTextDirection()
                            switch question.answer {
                            case .waiting: ProgressView("Thinking on the side…")
                            case .answered(let text): MarkdownView(text)
                            case .failed(let reason): Text(verbatim: reason).foregroundStyle(Theme.needsYouInk)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                    }
                    .background(Theme.pane)
                    .navigationTitle("Side question")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { readsAnswer = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }

        private var title: LocalizedStringKey {
            switch question.answer {
            case .waiting: "Thinking on the side…"
            case .answered: "Side answer"
            case .failed: "Couldn’t answer"
            }
        }

        @ViewBuilder private var status: some View {
            switch question.answer {
            case .waiting: ProgressView().controlSize(.small)
            case .answered: Image(systemName: "text.bubble").foregroundStyle(Theme.primary)
            case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.needsYouInk)
            }
        }
    }
#endif

/// The background tasks (`/bg`) still running, as one bar above the message box: the task when
/// there's one, a count and their names when there are more. Each answer joins the chat. On the Mac a
/// click opens each task in full.
struct BackgroundTasksBar: View {
    let tasks: [HermesKit.BackgroundTask]

    #if os(macOS)
        @State private var isOpen = false

        var body: some View {
            Button {
                isOpen.toggle()
            } label: {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).zoomedFrame(width: 16)
                    StatusWords(lead: lead, detail: tasks.map(\.task).joined(separator: " · "))
                    Spacer(minLength: 0)
                    StatusChevron(isOpen: isOpen)
                }
                .statusWords()
                .accessibilityHidden(true)
            }
            .statusWordsButton()
            .clientPopover(isPresented: $isOpen, arrowEdge: .top) { details }
            .statusSurface()
            // One button, not the spinner inside it.
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { isOpen.toggle() }
            .accessibilityLabel(Text(summary))
            .accessibilityHint(Text("Shows each task in full"))
        }

        private var details: some View {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tasks.count == 1 ? "Background task" : "Background tasks")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("You can keep chatting. Each answer joins this chat when it's done.")
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(tasks) { task in
                            if task.id != tasks.first?.id { Divider() }
                            HStack(alignment: .top, spacing: 8) {
                                ProgressView().controlSize(.mini).zoomedFrame(width: 16, height: 16)
                                Text(verbatim: task.task)
                                    .scaledFont(size: 13)
                                    .foregroundStyle(Theme.ink)
                                    .naturalTextDirection()
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 10)
                        }
                    }
                    .padding(.horizontal, 14)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 320)
                .fixedSize(horizontal: false, vertical: true)
            }
            .zoomedFrame(width: 340)
        }
    #else
        @State private var expanded = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            VStack(spacing: 0) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        StatusWords(lead: lead, detail: tasks.map(\.task).joined(separator: " · "))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.footnote.weight(.medium))
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.clickable)
                .accessibilityLabel(Text(summary))
                .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
                if expanded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(tasks) { task in
                                Text(verbatim: task.task).naturalTextDirection().textSelection(.enabled)
                            }
                        }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.bottom, 14)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 150)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(Theme.ink)
            .background(Theme.surface, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border).allowsHitTesting(false) }
        }
    #endif

    private var lead: String {
        tasks.count == 1
            ? String(localized: "Background task") : String(localized: "\(tasks.count) background tasks")
    }

    private var summary: String {
        let names = tasks.map(\.task)
        guard names.count > 1 else { return String(localized: "Running in background: \(names.first ?? "")") }
        return String(localized: "\(names.count) tasks running in background: \(names.joined(separator: " · "))")
    }
}
