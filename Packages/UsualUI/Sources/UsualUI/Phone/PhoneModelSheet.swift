#if os(iOS)
    import HermesKit
    import SwiftUI

    /// Every model the Bot can run on: a search, the providers in a row to narrow it to one, and each
    /// model with its maker's logo. How hard it thinks and what the pick is for stay at the foot.
    struct PhoneModelSheet: View {
        let source: PhoneModelSource
        let picking: ModelPicking
        @State private var query = ""
        /// The provider the list is narrowed to; `nil` for all of them.
        @State private var provider: String?
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                list
                    .safeAreaBar(edge: .top, spacing: 0) { if source.providers.count > 1 { rail } }
                    .safeAreaBar(edge: .bottom, spacing: 0) { foot }
                    .scrollEdgeEffectStyle(.soft, for: .top)
                    // The foot has words of its own, which the models must not show through.
                    .scrollEdgeEffectStyle(.hard, for: .bottom)
                    .searchable(
                        text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Text("Search models")
                    )
                    .navigationTitle("Model")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button {
                                dismiss()
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .accessibilityLabel(Text("Close"))
                        }
                    }
            }
            .presentationDetents([.fraction(0.72), .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(36)
            .task { await source.load() }
        }

        // MARK: - Providers

        private var rail: some View {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(Text("All"), isPicked: provider == nil) { provider = nil }
                    ForEach(source.providers) { row in
                        chip(
                            Text(verbatim: row.name), maker: .provider(slug: row.slug, name: row.name),
                            isPicked: provider == row.slug
                        ) {
                            provider = provider == row.slug ? nil : row.slug
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .accessibilityLabel(Text("Providers"))
        }

        private func chip(
            _ title: Text, maker: ModelMaker? = nil, isPicked: Bool, action: @escaping () -> Void
        ) -> some View {
            Button {
                withAnimation(.smooth(duration: 0.2)) { action() }
            } label: {
                HStack(spacing: 7) {
                    if let maker { MakerMark(maker: maker, size: 18) }
                    title.scaledFont(size: 15, weight: .medium).foregroundStyle(Theme.ink).lineLimit(1)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 38)
                .background(Theme.ink.opacity(isPicked ? 0.16 : 0.06), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
        }

        // MARK: - Models

        @ViewBuilder private var list: some View {
            let groups = groups
            List {
                ForEach(groups, id: \.provider.id) { group in
                    Section {
                        ForEach(group.models, id: \.self) { row($0) }
                    } header: {
                        if groups.count > 1 {
                            Text(verbatim: group.provider.name)
                                .scaledFont(size: 13, weight: .medium)
                                .foregroundStyle(Theme.secondaryInk)
                                .textCase(nil)
                        }
                    }
                    .listSectionSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .overlay {
                if groups.isEmpty {
                    if !query.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else if source.isLoading {
                        ProgressView()
                    } else {
                        ContentUnavailableView {
                            Label("Couldn't load the models", systemImage: "cpu")
                        } description: {
                            Text(verbatim: source.problem ?? "")
                        } actions: {
                            Button("Try Again") { Task { await source.load() } }.buttonStyle(.bordered)
                        }
                    }
                }
            }
        }

        private func row(_ model: StartModel) -> some View {
            Button {
                source.pick(model, with: picking)
            } label: {
                HStack(spacing: 14) {
                    MakerMark(maker: .of(model: model.name, provider: model.provider), size: 24)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: ModelControls.short(model.name))
                            .scaledFont(size: 17)
                            .foregroundStyle(Theme.ink)
                        if model == source.standard {
                            Text("\(source.botName)'s default")
                                .scaledFont(size: 13)
                                .foregroundStyle(Theme.secondaryInk)
                        }
                    }
                    Spacer(minLength: 12)
                    if model == source.current { PhonePanelCheck() }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .accessibilityAddTraits(model == source.current ? .isSelected : [])
        }

        private var groups: [(provider: StartProvider, models: [StartModel])] {
            let words = query.lowercased().split(separator: " ").map(String.init)
            return source.providers.compactMap { row in
                guard provider == nil || provider == row.slug else { return nil }
                let models = row.models.filter { model in
                    let text = "\(model) \(ModelControls.short(model)) \(row.name)".lowercased()
                    return words.allSatisfy(text.contains)
                }
                return models.isEmpty ? nil : (row, models.map { StartModel(name: $0, provider: row.slug) })
            }
        }

        // MARK: - The foot

        private var foot: some View {
            VStack(spacing: 12) {
                ThinkingSlider(source: source)
                HStack(spacing: 12) {
                    scope
                }
                .scaledFont(size: 13)
                .foregroundStyle(Theme.secondaryInk)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)
        }

        /// What a pick changes, and how to make it more, or less, than that.
        @ViewBuilder private var scope: some View {
            switch source {
            case .chat(let thread, let name, _):
                Text(thread.isWorkspaceSession ? "For this session only" : "For this chat only")
                Spacer(minLength: 8)
                if source.current != source.standard {
                    Button("Make Default for \(name)") { Task { await picking.makeDefault(in: thread) } }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            case .start(let settings, let name, _):
                Text("For this session only")
                Spacer(minLength: 8)
                if settings.isPicked {
                    Button("Use \(name)'s Defaults") {
                        withAnimation(.smooth(duration: 0.25)) { settings.reset() }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
        }

    }
#endif
