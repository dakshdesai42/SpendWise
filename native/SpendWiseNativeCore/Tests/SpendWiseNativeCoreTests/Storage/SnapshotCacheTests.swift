import Foundation
import Testing
@testable import SpendWiseNativeCore

private struct Payload: Codable, Sendable, Equatable {
    let userId: String
    let month: String
    let total: Int
}

private func isolatedStore() -> SnapshotStore {
    SnapshotStore.temporary()
}

private func makeExpense(_ id: String, amount: Decimal = 10) -> Expense {
    Expense(
        id: id, userId: "u1", note: "n\(id)",
        category: "food", amount: amount, currency: "USD",
        date: Date(timeIntervalSince1970: 1_700_000_000),
        month: "2026-07", type: .expense
    )
}

private func makeSplitExpense(_ id: String, createdAt: Date = Date()) -> SplitExpense {
    SplitExpense(
        id: id,
        description: "Expense \(id)",
        amount: 10,
        currency: "USD",
        paidBy: "u1",
        participants: ["u1", "u2"],
        splitAmounts: ["u1": 5, "u2": 5],
        createdBy: "u1",
        createdAt: createdAt
    )
}

private func makeSplitSettlement(_ id: String, createdAt: Date = Date()) -> SplitSettlement {
    SplitSettlement(
        id: id,
        fromUid: "u2",
        toUid: "u1",
        amount: 5,
        currency: "USD",
        createdBy: "u2",
        createdAt: createdAt
    )
}

@Suite("Snapshot cache")
struct SnapshotCacheTests {

    @Test("What was saved is what comes back")
    func roundTrips() {
        let store = isolatedStore()
        let cache = SnapshotCache<Payload>(key: "k")
        let payload = Payload(userId: "u1", month: "2026-07", total: 3)

        cache.save(payload, to: store)
        #expect(cache.load(from: store, matching: { $0.userId == "u1" }) == payload)
    }

    @Test("A snapshot belonging to someone else never paints")
    func ownershipIsEnforced() {
        let store = isolatedStore()
        let cache = SnapshotCache<Payload>(key: "k")
        cache.save(Payload(userId: "u1", month: "2026-07", total: 3), to: store)

        #expect(cache.load(from: store, matching: { $0.userId == "someone-else" }) == nil)
        // Still on disk — the rightful owner can sign back in and use it.
        #expect(store.read("k") != nil)
    }

    @Test("A snapshot from an older model shape costs one slow launch, not every launch")
    func corruptSnapshotIsPurged() {
        let store = isolatedStore()
        let cache = SnapshotCache<Payload>(key: "k")
        store.write(Data("not a payload".utf8), for: "k")

        #expect(cache.load(from: store, matching: { _ in true }) == nil)
        #expect(store.read("k") == nil)
    }

    @Test("Clearing removes it")
    func clears() {
        let store = isolatedStore()
        let cache = SnapshotCache<Payload>(key: "k")
        cache.save(Payload(userId: "u1", month: "2026-07", total: 1), to: store)

        cache.clear(store)
        #expect(cache.load(from: store, matching: { _ in true }) == nil)
    }
}

@Suite("Feature caches keep their contracts")
struct FeatureSnapshotCacheTests {

    @Test("Home reads back the month it saved")
    func dashboardRoundTrip() {
        let store = isolatedStore()
        DashboardSnapshotCache.save(
            userId: "u1", month: "2026-07", currencyCode: "USD",
            expenses: [makeExpense("e1")], monthlyBudget: 500, store: store
        )

        let loaded = DashboardSnapshotCache.load(userId: "u1", month: "2026-07", store: store)
        #expect(loaded?.expenses.map(\.id) == ["e1"])
        #expect(loaded?.monthlyBudget == 500)
    }

    @Test("A different month, or a different account, does not paint")
    func dashboardScoping() {
        let store = isolatedStore()
        DashboardSnapshotCache.save(
            userId: "u1", month: "2026-07", currencyCode: "USD",
            expenses: [makeExpense("e1")], monthlyBudget: nil, store: store
        )

        #expect(DashboardSnapshotCache.load(userId: "u1", month: "2026-06", store: store) == nil)
        #expect(DashboardSnapshotCache.load(userId: "u2", month: "2026-07", store: store) == nil)
    }

    @Test("Home caps how much history it serializes")
    func dashboardBoundsSize() {
        let store = isolatedStore()
        let many = (0..<400).map { makeExpense("e\($0)") }
        DashboardSnapshotCache.save(
            userId: "u1", month: "2026-07", currencyCode: "USD",
            expenses: many, monthlyBudget: nil, store: store
        )

        let loaded = DashboardSnapshotCache.load(userId: "u1", month: "2026-07", store: store)
        #expect(loaded?.expenses.count == 300)
    }

    @Test("Split refuses to paint for an empty or mismatched user")
    func splitScoping() {
        let store = isolatedStore()
        SplitSnapshotCache.save(
            userId: "u1", friends: [], groups: [], expenses: [], settlements: [],
            mutedGroupIds: ["g1"], store: store
        )

        #expect(SplitSnapshotCache.load(userId: "u1", store: store)?.mutedGroupIds == ["g1"])
        #expect(SplitSnapshotCache.load(userId: "u2", store: store) == nil)
        #expect(SplitSnapshotCache.load(userId: "", store: store) == nil)
    }

    @Test("Split loads a complete ledger at the 400-row boundary")
    func splitLoadsCompleteLedgerAtCap() {
        let store = isolatedStore()
        let expenses = (0..<400).map { makeSplitExpense("e\($0)") }
        let settlements = (0..<400).map { makeSplitSettlement("s\($0)") }

        SplitSnapshotCache.save(
            userId: "u1", friends: [], groups: [],
            expenses: expenses, settlements: settlements,
            mutedGroupIds: [], store: store
        )

        let loaded = SplitSnapshotCache.load(userId: "u1", store: store)
        #expect(loaded?.expenses.count == 400)
        #expect(loaded?.settlements.count == 400)
        #expect(loaded?.sourceExpenseCount == 400)
        #expect(loaded?.sourceSettlementCount == 400)
    }

    @Test("Split never hydrates balances when expenses exceeded the cache cap")
    func splitRejectsCappedExpensesAndOverwritesStaleCache() {
        let store = isolatedStore()
        SplitSnapshotCache.save(
            userId: "u1", friends: [], groups: [],
            expenses: [makeSplitExpense("stale")], settlements: [],
            mutedGroupIds: [], store: store
        )

        let expenses = (0..<401).map { makeSplitExpense("e\($0)") }
        SplitSnapshotCache.save(
            userId: "u1", friends: [], groups: [],
            expenses: expenses, settlements: [],
            mutedGroupIds: [], store: store
        )

        #expect(SplitSnapshotCache.load(userId: "u1", store: store) == nil)
        #expect(store.read("spendwise.split.snapshot") == nil)
    }

    @Test("Split never hydrates balances when settlements exceeded the cache cap")
    func splitRejectsCappedSettlements() {
        let store = isolatedStore()
        let settlements = (0..<401).map { makeSplitSettlement("s\($0)") }

        SplitSnapshotCache.save(
            userId: "u1", friends: [], groups: [],
            expenses: [], settlements: settlements,
            mutedGroupIds: [], store: store
        )

        #expect(SplitSnapshotCache.load(userId: "u1", store: store) == nil)
    }

    @Test("An incomplete Split snapshot is purged only for its owning account")
    func incompleteSplitSnapshotKeepsAccountScoping() {
        let store = isolatedStore()
        let expenses = (0..<401).map { makeSplitExpense("e\($0)") }
        SplitSnapshotCache.save(
            userId: "u1", friends: [], groups: [],
            expenses: expenses, settlements: [],
            mutedGroupIds: [], store: store
        )

        #expect(SplitSnapshotCache.load(userId: "u2", store: store) == nil)
        #expect(store.read("spendwise.split.snapshot") != nil)

        #expect(SplitSnapshotCache.load(userId: "u1", store: store) == nil)
        #expect(store.read("spendwise.split.snapshot") == nil)
    }

    @Test("Sign-out clears both caches")
    func clearingOnSignOut() {
        let store = isolatedStore()
        DashboardSnapshotCache.save(
            userId: "u1", month: "2026-07", currencyCode: "USD",
            expenses: [makeExpense("e1")], monthlyBudget: nil, store: store
        )
        SplitSnapshotCache.save(
            userId: "u1", friends: [], groups: [], expenses: [], settlements: [],
            mutedGroupIds: [], store: store
        )

        DashboardSnapshotCache.clear(store: store)
        SplitSnapshotCache.clear(store: store)

        #expect(DashboardSnapshotCache.load(userId: "u1", month: "2026-07", store: store) == nil)
        #expect(SplitSnapshotCache.load(userId: "u1", store: store) == nil)
    }
}
