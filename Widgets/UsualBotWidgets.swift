import HermesKit
import SwiftUI
import WidgetKit

/// The widget extension: who waits on you and who works (Home Screen, Lock Screen, the Mac's
/// desktop). It reads only what the app leaves in the App Group folder (`GlanceStore`) and never
/// reaches the gateway.
@main
struct UsualBotWidgets: WidgetBundle {
    var body: some Widget {
        GlanceWidget()
    }
}

extension Color {
    /// `#RRGGBB`, or grey for anything else.
    init(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            self = .gray
            return
        }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }
}

/// Io, the app's mark: one colour with its eyes cut out, so it also reads on a tinted Home Screen
/// and the Lock Screen.
struct IoMark: View {
    nonisolated static let lilac = "#BAACFF"
    nonisolated static let ink = "#181425"
    /// The lilac for a light ground.
    nonisolated static let deep = "#6046AC"

    var size: CGFloat

    var body: some View {
        Image("IoMark")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A Bot's avatar as the app drew it (`GlanceStore.picture`), or its colour and initial where the
/// app hasn't drawn one; a room as its colour and two people.
struct ChatDot: View {
    let id: String
    let name: String
    let tint: String
    var isRoom = false
    /// The widget gallery's sample of the main Bot. A real one shows what the app drew for it.
    var isSampleIo = false
    var size: CGFloat = 26

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if isSampleIo {
                Circle()
                    .fill(Color(hex: IoMark.ink))
                    .frame(width: size, height: size)
                    .overlay { IoMark(size: size * 0.7).foregroundStyle(Color(hex: IoMark.lilac)) }
            } else if !isRoom, let picture = Self.picture(id, dark: colorScheme == .dark) {
                picture
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Circle()
                    .fill(Color(hex: tint).gradient)
                    .frame(width: size, height: size)
                    .overlay {
                        if isRoom {
                            Image(systemName: "person.2.fill")
                                .font(.system(size: size * 0.42, weight: .semibold))
                                .foregroundStyle(onTint)
                        } else {
                            Text(String(name.prefix(1)).uppercased())
                                .font(.system(size: size * 0.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(onTint)
                        }
                    }
            }
        }
        .accessibilityHidden(true)
    }

    /// White is too faint on lilac.
    private var onTint: Color { tint.uppercased() == IoMark.lilac ? Color(hex: IoMark.ink) : .white }

    private static func picture(_ id: String, dark: Bool) -> Image? {
        guard let data = GlanceStore.appGroup()?.picture(for: id, dark: dark) else { return nil }
        #if os(iOS)
            return UIImage(data: data).map(Image.init(uiImage:))
        #else
            return NSImage(data: data).map(Image.init(nsImage:))
        #endif
    }
}
