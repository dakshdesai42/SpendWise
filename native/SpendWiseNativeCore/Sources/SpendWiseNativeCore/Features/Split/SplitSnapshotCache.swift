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
    private static let cache = SnapshotCache<Snapshot>(key: "spendwise.split.snapshot")
    // Enough for every Split surface (groups, who-owes-who, recent activity
    // preview) without serializing a power user's entire multi-year history.
    private static let maxExpenses = 400
    private static let maxSettlements = 400

    public struct Snapshot: Codable, Sendable {
        public let userId: String
        public let friends: [SplitFriend]
        public let groups: [SplitGroup]
        public let expenses: [SplitExpense]
        public let settlements: [SplitSettlement]
        /// Counts before the on-disk bounds were applied. Balance hydration is
        /// safe only when every source row made it into the cached arrays.
        public let sourceExpenseCount: Int
        public let sourceSettlementCount: Int
        public let mutedGroupIds: [String]
        public let savedAt: Date

        fileprivate var containsCompleteLedger: Bool {
            sourceExpenseCount == expenses.count
                && sourceSettlementCount == settlements.count
        }
    }

    public static func load(
        userId: String,
        store: SnapshotStore
    ) -> Snapshot? {
        guard !userId.isEmpty else { return nil }
        guard let snapshot = cache.load(from: store, matching: { $0.userId == userId }) else {
            return nil
        }

        // A recent slice is useful for activity previews, but it is not a
        // ledger: hydrating balances from it can silently show the wrong debt.
        // Purge only after the ownership predicate matched, so asking for a
        // different account never destroys the rightful owner's snapshot.
        guard snapshot.containsCompleteLedger else {
            cache.clear(store)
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
        store: SnapshotStore
    ) {
        guard !userId.isEmpty else { return }
        let snapshot = Snapshot(
            userId: userId,
            friends: friends,
            groups: groups,
            // Newest first, bounded — the recent slice is all any surface needs.
            expenses: Array(expenses.sorted { $0.createdAt > $1.createdAt }.prefix(maxExpenses)),
            settlements: Array(settlements.sorted { $0.createdAt > $1.createdAt }.prefix(maxSettlements)),
            // Always write the pre-cap counts. If this load grew beyond either
            // bound, the incomplete marker must replace an older complete cache
            // rather than leave stale balances eligible for the next launch.
            sourceExpenseCount: expenses.count,
            sourceSettlementCount: settlements.count,
            mutedGroupIds: mutedGroupIds,
            savedAt: Date()
        )
        cache.save(snapshot, to: store)
    }

    public static func clear(store: SnapshotStore) {
        cache.clear(store)
    }
}
