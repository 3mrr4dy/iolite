#if os(iOS)
    import HermesKit
    import SwiftUI

    /// iPhone's Model sheet, set as a page: a heading, a search, every model by provider starting with
    /// the one in use, and that model's thinking levels held at the foot. The model in use is marked
    /// where it's listed and nowhere else.
    struct PhoneModelSheet<Foot: View>: View {
        let model: StartModel?
        let standard: StartModel?
        let providers: [StartProvider]
        let thinking: StartThinking
        let level: ReasoningLevel?
        let label: (ReasoningLevel) -> String
        /// What a pick here changes, under the heading.
        let scope: String
        let isLoading: Bool
        let problem: String?
        /// Why nothing can be picked now; the list stays to read.
        var locked: String?
        /// Being switched to, until the gateway says.
        var switching: StartModel?
        let load: () async -> Void
        let choose: (StartModel) -> Void
        let setLevel: (ReasoningLevel) -> Void
        /// Back to the Bot's own level; `nil` where a chat already has one of its own.
        var clearLevel: (() -> Void)?
        var levelNote: String?
        /// Back to the Bot's own model and level, where something else is picked.
        var reset: Reset?
        @ViewBuilder let foot: Foot

        struct Reset {
            let label: String
            let action: () -> Void
        }

        @State private var query = ""
        @State private var opened: Set<String> = []
        @State private var detent = PhoneModelPage.resting
        /// The search raised the sheet, so leaving it puts the sheet back.
        @State private var raisedForSearch = false
        @FocusState private var searches: Bool
        @Environment(\.dismiss) private var dismiss
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(\.verticalSizeClass) private var verticalSizeClass
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var isSearching: Bool { !query.allSatisfy(\.isWhitespace) }
        private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.22) }
        /// Held at the foot, except where that would leave the list no room: then it leads the list.
        private var holdsThinking: Bool { !dynamicTypeSize.isAccessibilitySize && verticalSizeClass != .compact }
        private var offersThinking: Bool { model != nil && (thinking != .none || reset != nil) }

        var body: some View {
            VStack(spacing: 0) {
                heading
                search
                models
                if holdsThinking, offersThinking, !searches, !isSearching {
                    thinkingPanel
                        .padding(.top, 14)
                        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
                }
            }
            .presentationBackground(Theme.pane)
            .presentationDetents([PhoneModelPage.resting, .large], selection: $detent)
            .presentationDragIndicator(.visible)
            // The heading drags the sheet; the list scrolls from the first touch.
            .presentationContentInteraction(.scrolls)
            .sensoryFeedback(.selection, trigger: level)
            .sensoryFeedback(.selection, trigger: model)
            .onChange(of: searches) { _, searches in
                if searches, detent != .large {
                    raisedForSearch = true
                    detent = .large
                } else if !searches, !isSearching, raisedForSearch {
                    raisedForSearch = false
                    detent = PhoneModelPage.resting
                }
            }
            .task { await load() }
        }

        // MARK: - The top of the page

        private var heading: some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Model")
                        .scaledFont(size: 28, weight: .medium, design: .serif)
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    Button {
                        dismiss()
                    } label: {
                        Text("Done")
                            .scaledFont(size: 17, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.clickable)
                }
                Text(verbatim: scope)
                    .scaledFont(size: 15)
                    .foregroundStyle(Theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PhoneModelPage.margin)
            .padding(.top, 20)
        }

        /// A ruled line to write on. It darkens while it has the keyboard.
        private var search: some View {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(searches ? Theme.ink : Theme.secondaryInk)
                    .accessibilityHidden(true)
                TextField(
                    "", text: $query, prompt: Text("Search all models").foregroundStyle(Theme.placeholderInk)
                )
                .textInputTint()
                .scaledFont(size: 17)
                .foregroundStyle(Theme.ink)
                .naturalTextDirection()
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($searches)
                .accessibilityLabel(Text("Search all models"))
                .accessibilityAddTraits(.isSearchField)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark")
                            .scaledFont(size: 14, weight: .bold)
                            .foregroundStyle(Theme.ink)
                            .frame(width: 44, height: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.clickable)
                    .accessibilityLabel(Text("Clear search"))
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
            .onTapGesture { searches = true }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Theme.ink.opacity(searches ? 0.85 : 0.2))
                    .frame(height: searches ? 1.5 : 1)
                    .animation(.easeOut(duration: 0.15), value: searches)
            }
            .padding(.horizontal, PhoneModelPage.margin)
            .padding(.top, 8)
        }

        // MARK: - Every model

        private var models: some View {
            let groups = PhoneModelRows.groups(providers, current: model, query: query, opened: opened)
            return ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !holdsThinking, offersThinking, !isSearching { thinkingPanel.padding(.top, 20) }
                        if let locked { notice(locked) }
                        if providers.isEmpty { loading }
                        ForEach(groups) { group in section(group) }
                        if !isSearching, model != nil { foot.padding(.horizontal, PhoneModelPage.margin) }
                    }
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.immediately)
                .overlay {
                    if isSearching, groups.isEmpty, !providers.isEmpty { nothingFound }
                }
                // The one in use can be well down a provider that's listed whole.
                .onChange(of: providers.isEmpty, initial: true) { _, isEmpty in
                    if !isEmpty, holdsThinking, let model { proxy.scrollTo(model, anchor: .center) }
                }
            }
        }

        @ViewBuilder private func section(_ group: PhoneModelRows.Group) -> some View {
            let isUsed = group.slug == model?.provider
            if group.isFolded || group.isOpened && !isUsed {
                Button {
                    toggle(group)
                } label: {
                    providerName(group, opens: true)
                }
                .buttonStyle(PhonePageRowPress())
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(group.isFolded ? Text("Folded") : Text("Open"))
                .accessibilityHint(group.isFolded ? Text("Shows this provider's models") : Text("Folds this provider"))
            } else {
                providerName(group, opens: false).accessibilityAddTraits(.isHeader)
            }
            ForEach(group.rows) { row($0).id($0.model) }
            // The provider in use is never folded whole, only cut to its first few.
            if isUsed, group.hidden > 0 || group.isOpened {
                Button {
                    toggle(group)
                } label: {
                    HStack(spacing: 6) {
                        if group.hidden > 0 {
                            Text("Show all \(group.total) \(group.name) models")
                        } else {
                            Text("Show fewer")
                        }
                        chevron(up: group.hidden == 0)
                    }
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                    .modifier(PhonePageRow())
                }
                .buttonStyle(PhonePageRowPress())
            }
        }

        private func providerName(_ group: PhoneModelRows.Group, opens: Bool) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: group.name)
                    .scaledFont(size: 20, weight: .medium, design: .serif)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if opens {
                    Text("^[\(group.total) model](inflect: true)")
                        .scaledFont(size: 15)
                        .foregroundStyle(Theme.secondaryInk)
                    chevron(up: !group.isFolded)
                }
            }
            .padding(.top, 14)
            .modifier(PhonePageRow())
        }

        private func chevron(up: Bool) -> some View {
            Image(systemName: "chevron.down")
                .scaledFont(size: 12, weight: .bold)
                .foregroundStyle(Theme.ink)
                .rotationEffect(.degrees(up ? 180 : 0))
                .accessibilityHidden(true)
        }

        private func toggle(_ group: PhoneModelRows.Group) {
            withAnimation(motion) {
                if opened.remove(group.slug) == nil { opened.insert(group.slug) }
            }
        }

        private func row(_ row: PhoneModelRows.Row) -> some View {
            let isUsed = row.model == model
            return Button {
                if !isUsed { choose(row.model) }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: row.title)
                            .scaledFont(size: 17, weight: isUsed ? .semibold : .regular)
                            .foregroundStyle(locked == nil || isUsed ? Theme.ink : Theme.secondaryInk)
                        if let detail = row.detail {
                            Text(verbatim: detail).scaledFont(size: 13).foregroundStyle(Theme.secondaryInk)
                        }
                        if row.model == standard {
                            Text("Default").scaledFont(size: 13).foregroundStyle(Theme.secondaryInk)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    if row.model == switching {
                        ProgressView().accessibilityLabel(Text("Switching"))
                    } else if isUsed {
                        Image(systemName: "checkmark")
                            .scaledFont(size: 16, weight: .bold)
                            .foregroundStyle(Theme.primary)
                            .accessibilityHidden(true)
                    }
                }
                .modifier(PhonePageRow())
                .background(isUsed ? Theme.primary.opacity(0.13) : .clear)
            }
            .buttonStyle(PhonePageRowPress())
            .disabled(switching != nil || locked != nil)
            .accessibilityAddTraits(isUsed ? .isSelected : [])
        }

        // MARK: - Nothing to list

        @ViewBuilder private var loading: some View {
            if isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    // ellipsis: under way, nothing to press
                    Text("Loading models…").scaledFont(size: 17).foregroundStyle(Theme.secondaryInk)
                }
                .padding(.top, 14)
                .modifier(PhonePageRow())
                .accessibilityElement(children: .combine)
            } else {
                if let problem { notice(problem) }
                Button {
                    Task { await load() }
                } label: {
                    Text("Try Again")
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                        .modifier(PhonePageRow())
                }
                .buttonStyle(PhonePageRowPress())
            }
        }

        private func notice(_ words: String) -> some View {
            Text(verbatim: words)
                .scaledFont(size: 15)
                .foregroundStyle(Theme.needsYouInk)
                .naturalTextDirection()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PhoneModelPage.margin)
                .padding(.top, 18)
        }

        private var nothingFound: some View {
            VStack(spacing: 6) {
                Text("No models found")
                    .scaledFont(size: 20, weight: .medium, design: .serif)
                    .foregroundStyle(Theme.ink)
                Text("Try part of a name, or a provider.")
                    .scaledFont(size: 15)
                    .foregroundStyle(Theme.secondaryInk)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, PhoneModelPage.margin)
            .accessibilityElement(children: .combine)
        }

        // MARK: - Thinking

        private var thinkingPanel: some View {
            VStack(alignment: .leading, spacing: 2) {
                PhoneThinkingLevels(
                    thinking: thinking, level: level, label: label, note: levelNote, set: setLevel, clear: clearLevel)
                if let reset {
                    Button(action: reset.action) {
                        Text(verbatim: reset.label)
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                            .underline()
                            .multilineTextAlignment(.leading)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.clickable)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // These are the old model's until the gateway says it switched.
            .disabled(switching != nil || locked != nil)
            .opacity(switching == nil && locked == nil ? 1 : 0.45)
            .padding(.horizontal, PhoneModelPage.margin)
            .padding(.bottom, 8)
        }
    }

    enum PhoneModelPage {
        static let margin: CGFloat = 20
        static let resting = PresentationDetent.fraction(0.74)
    }

    /// A line of the page that answers a tap anywhere across it.
    struct PhonePageRow: ViewModifier {
        func body(content: Content) -> some View {
            content
                .padding(.horizontal, PhoneModelPage.margin)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
        }
    }

    /// Inked across under the finger, edge to edge.
    struct PhonePageRowPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(Theme.ink.opacity(configuration.isPressed ? 0.08 : 0))
                .animation(configuration.isPressed ? nil : .easeOut(duration: 0.2), value: configuration.isPressed)
        }
    }
#endif
