import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
struct BillReminderPreferencesTests {
    @Test
    func daysAheadClampsAndPersistsWithoutSelfMutation() {
        let suiteName = "BillReminderPreferencesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = BillReminderPreferencesStore(userDefaults: defaults)

        store.daysAhead = 0
        #expect(store.daysAhead == 1)
        #expect(defaults.integer(forKey: "spendwise.billReminders.daysAhead") == 1)

        store.daysAhead = 30
        #expect(store.daysAhead == 21)
        #expect(defaults.integer(forKey: "spendwise.billReminders.daysAhead") == 21)

        store.daysAhead = 14
        #expect(store.daysAhead == 14)
        #expect(defaults.integer(forKey: "spendwise.billReminders.daysAhead") == 14)
    }
}
