import Foundation

// MARK: - Dashboard snapshot cache
//
// LAUNCH SPEED: the profile already stale-while-revalidates; this does the
// same for Home's CONTENT. After every successful dashboard load we persist
// the month's raw ingredients (expenses + budget) — everything else on Home
// derives from them. On the next cold launch, Home hydrates from this cache
// in milliseconds and paints fully formed while the network refresh runs
// behind the sync strip.
//
// Keyed by user AND month so another account (or a stale month) can never
// leak onto the screen. Cleared on sign-out alongside the profile cache.
public enum DashboardSnapshotCache {
    private static let key = "spendwise.home.snapshot"
    /// Enough for every Home surface (today, recap, categories, trends seed)
    /// without serializing a power-user's entire history.
    private static let maxExpenses = 300

    public struct Snapshot: Codable {
        public let userId: String
        public let month: String
        public let currencyCode: String
        public let expenses: [Expense]
        public let monthlyBudget: Decimal?
        public let savedAt: Date
    }

    public static func load(
        userId: String,
        month: String,
        defaults: UserDefaults = .standard
    ) -> Snapshot? {
        guard let data = defaults.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.userId == userId,
              snapshot.month == month else {
            return nil
        }
        return snapshot
    }

    public static func save(
        userId: String,
        month: String,
        currencyCode: String,
        expenses: [Expense],
        monthlyBudget: Decimal?,
        defaults: UserDefaults = .standard
    ) {
        let snapshot = Snapshot(
            userId: userId,
            month: month,
            currencyCode: currencyCode,
            expenses: Array(expenses.prefix(maxExpenses)),
            monthlyBudget: monthlyBudget,
            savedAt: Date()
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: key)
        }
    }

    public static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
