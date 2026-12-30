import SwiftUI

/// When the message box offers the larger editor: from five laid-out lines, wrapping counted,
/// and never while a take or a call has the box.
enum DraftExpand {
    static let afterLines = 4

    /// `lines` is how many lines the field has laid out.
    static func shows(lines: Int, taking: Bool) -> Bool {
        !taking && lines > afterLines
    }

    /// Lines from the field's laid-out height, so a wrapped line counts as its own.
    static func lines(fieldHeight: CGFloat, lineHeight: CGFloat) -> Int {
        guard lineHeight > 0, fieldHeight > 0 else { return 1 }
        return max(1, Int((fieldHeight / lineHeight).rounded()))
    }
}

/// The expand control in the message box: a bare glyph, no fill, over iPhone's Send.
struct DraftExpandButton: View {
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    #if os(iOS)
        private static let glyph: CGFloat = 15
        static let target: CGFloat = 44
        /// Glyph centre, from the box's right edge and from its top.
        static let fromTrailing: CGFloat = 26
        static let fromTop: CGFloat = 28
        static let extraTrailing: CGFloat = 34
    #else
        private static let glyph: CGFloat = 13
        static let target: CGFloat = 28
        /// Glyph centre, left of the message box's scroll knob.
        static let fromTrailing: CGFloat = 46
        static let fromTop: CGFloat = 22
        static let extraTrailing: CGFloat = 30
    #endif

    private static var ink: Color {
        #if os(iOS)
            Theme.ink
        #else
            Theme.secondaryInk
        #endif
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: Self.glyph, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(Self.ink)
                .frame(width: Self.target, height: Self.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.clickable)
        .accessibilityLabel(Text("Expand Draft"))
        .accessibilityHint(Text("Opens the draft in a larger editor."))
        #if os(macOS)
            .tip("Open in editor (⌥⌘E)", hint: false)
            .clickable()
        #endif
    }
}
