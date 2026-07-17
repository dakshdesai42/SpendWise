import Testing
import SwiftUI
@testable import SpendWiseNativeCore

struct AppAppearancePreferenceTests {
    @Test
    func invalidRawValueFallsBackToSystem() {
        #expect(AppAppearancePreference.value(for: "unknown") == .system)
    }

    @Test
    func colorSchemeMappingMatchesPreference() {
        #expect(AppAppearancePreference.system.colorScheme == nil)
        #expect(AppAppearancePreference.light.colorScheme == .light)
        #expect(AppAppearancePreference.dark.colorScheme == .dark)
    }

    @Test
    func labelsGiveThemesAProductIdentity() {
        #expect(AppAppearancePreference.light.title == "Daylight")
        #expect(AppAppearancePreference.dark.title == "Midnight")
    }
}
