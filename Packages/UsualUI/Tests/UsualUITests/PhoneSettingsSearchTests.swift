import Testing

@testable import UsualUI

struct PhoneSettingsSearchTests {
    @Test func includesPhoneControlsOnly() {
        #expect(SettingsPage.phonePages(matching: "  ") == [.general, .notifications, .voice, .privacy, .usage])
        #expect(SettingsPage.phonePages(matching: "voice calls") == [.voice])
        #expect(SettingsPage.phonePages(matching: "Face ID") == [.privacy])
        #expect(SettingsPage.phonePages(matching: "unrelated query").isEmpty)
    }

    @Test func mixedLanguageSearch() {
        #expect(SettingsPage.phonePages(matching: "البصمة") == [.privacy])
        #expect(SettingsPage.phonePages(matching: "إشْعَارَات") == [.notifications])
        #expect(SettingsPage.phonePages(matching: "Hermes خادم") == [.gateway])
        #expect(SettingsPage.phonePages(matching: "الخط dark") == [.general])
    }
}
