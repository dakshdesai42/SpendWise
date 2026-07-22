import Foundation

// MARK: - Split snapshot cache
//
// LAUNCH SPEED for the Split tab. Home already paints instantly from a disk
// snapshot; Split still showed "Loading shared expenses" on a cold open.
// After every successful load we persist the tab's raw ingredients — friends,
// groups, and a bounded slice of recent expenses/settlements — and on the
// next cold launch the tab hydrates from disk in milliseconds and draws fully
// formed (groups, balances, activity) while the network refresh runs behind
// the sync strip.
//
// Keyed by user so another account can never leak onto the screen. Balances
// recompute from the cached ledger, so what paints is real, not a screenshot.
// Cleared on sign-out alongside the other caches.
public enum SplitSnapshotCache {
    private static let key = "spendwise.split.snapshot"
    // Enough for every Split surface (groups, who-owes-who, recent activity
    // preview) without serializing a power user's entire multi-year history.
    private static let maxExpenses = 400
    private static let maxSettlements = 400

    public struct Snapshot: Codable {
        public let userId: String
        public let friends: [SplitFriend]
        public let groups: [SplitGroup]
        public let expenses: [SplitExpense]
        public let settlements: [SplitSettlement]
        public let mutedGroupIds: [String]
        public let savedAt: Date
    }

    public static func load(
        userId: String,
        defaults: UserDefaults = .standard
    ) -> Snapshot? {
        guard !userId.isEmpty,
              let data = defaults.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.userId == userId else {
            return nil
        }
        return snapshot
    }

    public static func save(
        userId: String,
        friends: [SplitFriend],
        groups: [SplitGroup],
        expenses: [SplitExpense],
        settlements: [SplitSettlement],
        mutedGroupIds: [String],
        defaults: UserDefaults = .standard
    ) {
        guard !userId.isEmpty else { return }
        let snapshot = Snapshot(
            userId: userId,
            friends: friends,
            groups: groups,
            // Newest first, bounded — the recent slice is all any surface needs.
            expenses: Array(expenses.sorted { $0.createdAt > $1.createdAt }.prefix(maxExpenses)),
            settlements: Array(settlements.sorted { $0.createdAt > $1.createdAt }.prefix(maxSettlements)),
            mutedGroupIds: mutedGroupIds,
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
