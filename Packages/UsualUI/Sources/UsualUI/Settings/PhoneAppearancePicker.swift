import SwiftUI

extension SettingsPage {
    var phoneSummary: LocalizedStringResource {
        switch self {
        case .general: "Chat, text size and appearance"
        case .notifications: "Alerts, sounds and previews"
        case .privacy: "App lock and phone access"
        case .voice: "Dictation, playback and calls"
        case .usage: "Limits and usage by Bot"
        case .gateway: "Connection, models and keys"
        case .plugins: "Connected tools"
        }
    }

    static func phonePages(matching query: String) -> [SettingsPage] {
        let terms = SettingsSearch.words(query)
        var pages: [SettingsPage] = [.general, .notifications, .voice, .privacy, .usage]
        if terms.isEmpty { return pages }
        pages.append(.gateway)
        return pages.filter { page in
            let aliases: String =
                switch page {
                case .general:
                    "theme light dark system font simple advanced diagnostics مظهر عام محادثة الخط حجم داكن فاتح"
                case .notifications: "push messages إشعارات تنبيهات رسائل معاينة"
                case .privacy: "face id passcode permissions قفل خصوصية أمان بصمة صلاحيات"
                case .voice: "speech microphone read aloud صوت إملاء ميكروفون مكالمات"
                case .usage: "tokens cost plan quota رصيد استهلاك استخدام تكلفة توكن حدود"
                case .gateway:
                    "account login server address provider sign out hermes حساب سيرفر خادم اتصال مفاتيح بوابة نموذج موديل"
                case .plugins: ""
                }
            return SettingsSearch.matches(
                terms,
                in: [String(localized: page.title), String(localized: page.phoneSummary), aliases].joined(
                    separator: " "))
        }
    }
}

#if os(iOS)
    struct PhoneAppearancePicker: View {
        @Binding var appearance: String
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Appearance").font(.headline).accessibilityAddTraits(.isHeader)
                HStack(spacing: 12) {
                    choice("system", "System", scheme: nil)
                    choice("light", "Light", scheme: .light)
                    choice("dark", "Dark", scheme: .dark)
                }
            }
            .padding(.vertical, 12)
            .sensoryFeedback(.selection, trigger: appearance)
        }

        private func choice(_ key: String, _ title: LocalizedStringKey, scheme: ColorScheme?) -> some View {
            let selected = key == appearance
            return Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { appearance = key }
            } label: {
                VStack(spacing: 8) {
                    ZStack {
                        sample.environment(\.colorScheme, scheme ?? .light)
                        if scheme == nil {
                            sample.environment(\.colorScheme, .dark)
                                .mask {
                                    HStack(spacing: 0) {
                                        Color.clear; Color.black
                                    }
                                }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(selected ? Theme.primary : Theme.border, lineWidth: selected ? 2 : 1)
                    }
                    Text(title)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.primary : Theme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(title))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }

        private var sample: some View {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Spacer()
                    Capsule().fill(Theme.userBubble).frame(width: 42, height: 13)
                }
                Capsule().fill(Theme.ink.opacity(0.7)).frame(height: 4)
                Capsule().fill(Theme.secondaryInk.opacity(0.65)).frame(width: 32, height: 4)
            }
            .padding(.horizontal, 12)
            .frame(height: 62)
            .background(Theme.pane)
            .accessibilityHidden(true)
        }
    }
#endif
