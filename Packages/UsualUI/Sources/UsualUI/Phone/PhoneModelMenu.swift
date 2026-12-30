#if os(iOS)
    import HermesKit
    import SwiftUI

    /// The quick menu over the model's button: a few models with their makers' logos, how hard to
    /// think, and the way to all the rest.
    struct PhoneModelMenu: View {
        let source: PhoneModelSource
        let picking: ModelPicking
        let showAll: () -> Void
        let close: () -> Void
        /// Fixed as the menu opens, so a pick doesn't move the rows under your finger.
        @State private var models: [StartModel] = []

        var body: some View {
            VStack(spacing: 0) {
                ForEach(models, id: \.self) { model in
                    PhonePanelRow(
                        title: Text(verbatim: ModelControls.short(model.name)), isPicked: model == source.current
                    ) {
                        source.pick(model, with: picking)
                    } icon: {
                        MakerMark(maker: .of(model: model.name, provider: model.provider), size: 22)
                    } trailing: {
                        if model == source.current { PhonePanelCheck() }
                    }
                }
                if models.isEmpty {
                    Text(verbatim: source.problem ?? String(localized: "Reading the models…"))
                        .scaledFont(size: 15)
                        .foregroundStyle(Theme.secondaryInk)
                        .naturalTextDirection()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 14)
                }
                PhonePanelRow(title: Text("All models")) {
                    close()
                    showAll()
                } icon: {
                    PhonePanelIcon(systemImage: "square.grid.2x2")
                } trailing: {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.secondaryInk)
                        .accessibilityHidden(true)
                }
                if source.levels.count > 1 {
                    PhonePanelDivider()
                    ThinkingSlider(source: source)
                        .padding(.horizontal, 18)
                        .padding(.top, 6)
                        .padding(.bottom, 12)
                }
            }
            .padding(.vertical, 8)
            .onAppear { fill() }
            // The catalog came in while the menu showed "Reading the models…".
            .onChange(of: source.providers.count) { if models.count < 2 { fill() } }
        }

        private func fill() {
            models = PhoneModelSource.shortlist(
                current: source.current, standard: source.standard, providers: source.providers)
        }
    }

    /// How hard the model thinks, as one thick bar with a dot for each level: drag it, or tap where
    /// you want it. Nothing set reads "Default", the bar resting where the model does by itself.
    struct ThinkingSlider: View {
        let source: PhoneModelSource
        /// Where the finger is, until it lifts: the level is sent once.
        @State private var draft: Int?
        @Environment(\.layoutDirection) private var direction

        private var levels: [ReasoningLevel] { source.levels }
        private var set: Int? { source.level.flatMap(levels.firstIndex(of:)) }
        private var shown: Int { draft ?? set ?? source.restingLevel.flatMap(levels.firstIndex(of:)) ?? 0 }
        private var word: String {
            draft == nil && set == nil
                ? String(localized: "Default") : source.word(for: levels[min(shown, levels.count - 1)])
        }

        /// The level nearest a touch `x` along a bar `width` wide.
        static func index(at x: CGFloat, width: CGFloat, count: Int) -> Int {
            guard count > 1, width > 0 else { return 0 }
            return min(max(Int((x / width * CGFloat(count - 1)).rounded()), 0), count - 1)
        }

        var body: some View {
            if levels.count > 1 {
                VStack(spacing: 10) {
                    HStack {
                        Text("Thinking").foregroundStyle(Theme.ink)
                        Spacer(minLength: 12)
                        Text(verbatim: word)
                            .foregroundStyle(set == nil && draft == nil ? Theme.secondaryInk : Theme.ink)
                            .contentTransition(.opacity)
                    }
                    .scaledFont(size: 16)
                    .lineLimit(1)
                    bar
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Thinking"))
                .accessibilityValue(Text(verbatim: word))
                .accessibilityAdjustableAction { way in
                    let next = shown + (way == .increment ? 1 : -1)
                    if levels.indices.contains(next) { source.setLevel(levels[next]) }
                }
                .sensoryFeedback(.selection, trigger: shown)
            }
        }

        private var bar: some View {
            GeometryReader { space in
                let knob = space.size.height
                let travel = space.size.width - knob
                let step = travel / CGFloat(levels.count - 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.ink.opacity(0.1))
                    Capsule()
                        .fill(Theme.primary.opacity(set == nil && draft == nil ? 0.45 : 1))
                        .frame(width: knob + step * CGFloat(shown))
                    ForEach(levels.indices, id: \.self) { index in
                        Circle()
                            .fill(index <= shown ? Theme.primaryInk.opacity(0.55) : Theme.ink.opacity(0.28))
                            .frame(width: 5, height: 5)
                            .frame(width: knob, height: knob)
                            .offset(x: step * CGFloat(index) * (direction == .rightToLeft ? -1 : 1))
                            .opacity(index == shown ? 0 : 1)
                    }
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                        .padding(3)
                        .frame(width: knob, height: knob)
                        .offset(x: step * CGFloat(shown) * (direction == .rightToLeft ? -1 : 1))
                }
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in draft = level(at: value.location.x, width: travel, knob: knob) }
                        .onEnded { value in
                            source.setLevel(levels[level(at: value.location.x, width: travel, knob: knob)])
                            draft = nil
                        }
                )
                .animation(.snappy(duration: 0.18), value: shown)
            }
            .frame(height: 30)
        }

        private func level(at x: CGFloat, width: CGFloat, knob: CGFloat) -> Int {
            let along = direction == .rightToLeft ? width + knob - x : x
            return Self.index(at: along - knob / 2, width: width, count: levels.count)
        }
    }
#endif
