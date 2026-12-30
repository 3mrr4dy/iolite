#if os(iOS)
    import HermesKit
    import SwiftUI

    /// How hard the chosen model thinks, at the foot of the Model sheet where the thumb is: every level
    /// by name, weakest first, one tap each. Without a level of its own yet, a session says Default:
    /// the Bot's saved level isn't in its catalog.
    struct PhoneThinkingLevels: View {
        let thinking: StartThinking
        let level: ReasoningLevel?
        let label: (ReasoningLevel) -> String
        let note: String?
        let set: (ReasoningLevel) -> Void
        let clear: (() -> Void)?
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        var body: some View {
            switch thinking {
            case .none: EmptyView()
            case .managed: heading(String(localized: "Managed by provider"))
            case .fixed(let level): heading(String(localized: "Always \(label(level))"))
            case .choice(let levels):
                heading(note)
                // Large type gets a level to a line, so none is cut short.
                let layout =
                    dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(ChipFlow(spacing: 0))
                layout {
                    if let clear { word(String(localized: "Default"), isOn: level == nil, action: clear) }
                    ForEach(levels, id: \.self) { each in
                        word(label(each), isOn: each == level) { set(each) }
                    }
                }
                // The words line up with the page's text, their selection reaching past it.
                .padding(.horizontal, -Self.reach)
            }
        }

        private static let reach: CGFloat = 12

        private func heading(_ detail: String?) -> some View {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { headingWords(detail) }
                VStack(alignment: .leading, spacing: 2) { headingWords(detail) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }

        @ViewBuilder private func headingWords(_ detail: String?) -> some View {
            Text("Thinking").scaledFont(size: 15, weight: .semibold).foregroundStyle(Theme.ink)
            if let detail {
                Text(verbatim: detail).scaledFont(size: 13).foregroundStyle(Theme.secondaryInk)
            }
        }

        private func word(_ name: String, isOn: Bool, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Text(verbatim: name)
                    .scaledFont(size: 16, weight: isOn ? .semibold : .regular)
                    .foregroundStyle(isOn ? Theme.primaryInk : Theme.ink)
                    .padding(.horizontal, Self.reach)
                    .frame(minWidth: 44, minHeight: 36)
                    .background(
                        isOn ? Theme.primary : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.clickable)
            .animation(.easeOut(duration: 0.12), value: isOn)
            .accessibilityLabel(Text("Thinking: \(name)"))
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
#endif
