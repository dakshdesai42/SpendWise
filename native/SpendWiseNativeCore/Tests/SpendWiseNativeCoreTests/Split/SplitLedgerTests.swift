import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Fixtures

private func at(_ secondsFromEpoch: TimeInterval) -> Date {
    Date(timeIntervalSince1970: 1_700_000_000 + secondsFromEpoch)
}

private func expense(
    _ id: String,
    amount: Decimal = 10,
    groupId: String? = nil,
    createdAt: TimeInterval = 0
) -> SplitExpense {
    SplitExpense(
        id: id,
        description: "bill-\(id)",
        amount: amount,
        currency: "USD",
        paidBy: "me",
        participants: ["me", "friend"],
        splitAmounts: ["me": amount / 2, "friend": amount / 2],
        groupId: groupId,
        createdBy: "me",
        createdAt: at(createdAt)
    )
}

private func settlement(
    _ id: String,
    amount: Decimal = 5,
    groupId: String? = nil,
    createdAt: TimeInterval = 0
) -> SplitSettlement {
    SplitSettlement(
        id: id,
        fromUid: "friend",
        toUid: "me",
        amount: amount,
        currency: "USD",
        groupId: groupId,
        createdBy: "me",
        createdAt: at(createdAt)
    )
}

// MARK: - Ordering and identity

@Suite("Split ledger: ordering and identity")
struct SplitLedgerOrderingTests {

    @Test("Records come back newest first")
    func newestFirst() {
        let ordered = SplitLedger.canonical([
            expense("old", createdAt: 0),
            expense("new", createdAt: 100),
            expense("middle", createdAt: 50)
        ])

        #expect(ordered.map(\.id) == ["new", "middle", "old"])
    }

    /// A record can arrive from several places at once — the per-user query,
    /// a whole-room group pull, the offline queue, an optimistic insert. A
    /// duplicate would double a balance.
    @Test("The same record arriving twice is kept once")
    func duplicatesCollapse() {
        let canonical = SplitLedger.canonical([
            expense("e1", amount: 30, createdAt: 10),
            expense("e1", amount: 999, createdAt: 10),
            expense("e2", createdAt: 5)
        ])

        #expect(canonical.map(\.id) == ["e1", "e2"])
        // First occurrence wins: callers put the authoritative copy first.
        #expect(canonical.first?.amount == 30)
    }

    @Test("An empty ledger reports itself empty")
    func emptiness() {
        var ledger = SplitLedger()
        #expect(ledger.isEmpty)

        ledger.upsert(expense: expense("e1"))
        #expect(!ledger.isEmpty)
    }
}

// MARK: - Revision

@Suite("Split ledger: revision")
struct SplitLedgerRevisionTests {

    @Test("Construction is not a mutation")
    func startsAtZero() {
        let ledger = SplitLedger(expenses: [expense("e1")], settlements: [settlement("s1")])
        #expect(ledger.revision == 0)
    }

    /// The reason revision exists: derived caches (the activity feed, the
    /// group snapshot) compare it instead of recomputing.
    @Test("Every kind of mutation moves the revision")
    func everyMutationBumps() {
        var ledger = SplitLedger()
        var seen = ledger.revision

        ledger.upsert(expense: expense("e1"))
        #expect(ledger.revision != seen); seen = ledger.revision

        ledger.upsert(settlement: settlement("s1"))
        #expect(ledger.revision != seen); seen = ledger.revision

        ledger.changeEvents = []
        #expect(ledger.revision != seen); seen = ledger.revision

        ledger.expenses.append(expense("e2"))
        #expect(ledger.revision != seen); seen = ledger.revision

        ledger.removeExpense(id: "e2")
        #expect(ledger.revision != seen)
    }

    @Test("Removing something that was never there does not churn the revision")
    func noOpRemovalDoesNotBump() {
        var ledger = SplitLedger(expenses: [expense("e1")])
        let before = ledger.revision

        ledger.removeExpense(id: "not-here")
        ledger.removeSettlement(id: "also-not-here")

        #expect(ledger.revision == before)
    }
}

// MARK: - The live-merge contract

@Suite("Split ledger: live merge")
struct SplitLedgerLiveMergeTests {

    @Test("A fresh delivery wins for the ids it carries")
    func freshWins() {
        let result = SplitLedger.mergeLiveDelivery(
            fresh: [expense("e1", amount: 50, createdAt: 10)],
            existing: [expense("e1", amount: 10, createdAt: 10)],
            previouslyLiveIds: ["e1"]
        )

        #expect(result.merged.count == 1)
        #expect(result.merged.first?.amount == 50)
    }

    /// The deletion path. If a query used to deliver an id and no longer
    /// does, the record was deleted or the user lost access to it.
    @Test("An id the query used to deliver and no longer does disappears")
    func droppedIdVanishes() {
        let result = SplitLedger.mergeLiveDelivery(
            fresh: [expense("kept", createdAt: 10)],
            existing: [expense("kept", createdAt: 10), expense("deleted", createdAt: 5)],
            previouslyLiveIds: ["kept", "deleted"]
        )

        #expect(result.merged.map(\.id) == ["kept"])
    }

    /// The offline path. A parked write was never in the live set, so a
    /// snapshot that predates it must not erase it.
    @Test("A record from another source survives a snapshot that omits it")
    func recordFromAnotherSourceSurvives() {
        let result = SplitLedger.mergeLiveDelivery(
            fresh: [expense("from-server", createdAt: 10)],
            existing: [expense("parked-offline", createdAt: 20)],
            previouslyLiveIds: ["from-server"]
        )

        #expect(result.merged.map(\.id) == ["parked-offline", "from-server"])
    }

    @Test("Coverage carries forward, so the next delivery can detect a deletion")
    func coverageCarriesForward() {
        let first = SplitLedger.mergeLiveDelivery(
            fresh: [expense("a", createdAt: 10), expense("b", createdAt: 5)],
            existing: [],
            previouslyLiveIds: []
        )
        #expect(first.liveIds == ["a", "b"])

        // Second round: the server no longer sees "b".
        let second = SplitLedger.mergeLiveDelivery(
            fresh: [expense("a", createdAt: 10)],
            existing: first.merged,
            previouslyLiveIds: first.liveIds
        )

        #expect(second.merged.map(\.id) == ["a"])
        #expect(second.liveIds == ["a"])
    }

    @Test("An empty delivery clears exactly what that query covered, and nothing else")
    func emptyDeliveryIsScoped() {
        let result = SplitLedger.mergeLiveDelivery(
            fresh: [] as [SplitExpense],
            existing: [expense("was-live", createdAt: 10), expense("other-source", createdAt: 5)],
            previouslyLiveIds: ["was-live"]
        )

        #expect(result.merged.map(\.id) == ["other-source"])
    }

    // @MainActor because this is the one test here that crosses into
    // `SplitViewModel`, which is main-actor isolated; the rest exercise
    // `SplitLedger`, which is not.
    @MainActor
    @Test("The view model entry point still answers identically")
    func viewModelEntryPointMatches() {
        let fresh = [expense("a", createdAt: 10)]
        let existing = [expense("b", createdAt: 5)]

        let viaViewModel = SplitViewModel.mergeLiveDelivery(
            fresh: fresh, existing: existing, previouslyLiveIds: ["a"]
        )
        let viaLedger = SplitLedger.mergeLiveDelivery(
            fresh: fresh, existing: existing, previouslyLiveIds: ["a"]
        )

        #expect(viaViewModel.merged.map(\.id) == viaLedger.merged.map(\.id))
        #expect(viaViewModel.liveIds == viaLedger.liveIds)
    }
}

// MARK: - Group scoping

@Suite("Split ledger: group scoping")
struct SplitLedgerGroupTests {

    @Test("Replacing one group leaves other groups and ad-hoc records alone")
    func replaceGroupIsScoped() {
        var ledger = SplitLedger(
            expenses: [
                expense("trip-1", groupId: "trip", createdAt: 10),
                expense("flat-1", groupId: "flat", createdAt: 9),
                expense("adhoc-1", groupId: nil, createdAt: 8)
            ],
            settlements: [settlement("trip-s1", groupId: "trip", createdAt: 7)]
        )

        ledger.replaceGroup(
            "trip",
            expenses: [expense("trip-2", groupId: "trip", createdAt: 20)],
            settlements: []
        )

        #expect(Set(ledger.expenses.map(\.id)) == ["trip-2", "flat-1", "adhoc-1"])
        #expect(ledger.settlements.isEmpty)
    }

    /// A group snapshot cannot see writes still parked on disk, so the
    /// caller hands them back in.
    @Test("Retained records survive a group replacement")
    func retainedRecordsSurvive() {
        var ledger = SplitLedger(expenses: [expense("old", groupId: "trip", createdAt: 1)])

        ledger.replaceGroup(
            "trip",
            expenses: [expense("from-server", groupId: "trip", createdAt: 10)],
            settlements: [],
            retainedExpenses: [expense("parked", groupId: "trip", createdAt: 20)]
        )

        #expect(ledger.expenses.map(\.id) == ["parked", "from-server"])
    }

    @Test("A record present in both the snapshot and the retained set is kept once")
    func retainedDoesNotDuplicate() {
        var ledger = SplitLedger()

        ledger.replaceGroup(
            "trip",
            expenses: [expense("e1", amount: 30, groupId: "trip", createdAt: 10)],
            settlements: [],
            retainedExpenses: [expense("e1", amount: 999, groupId: "trip", createdAt: 10)]
        )

        #expect(ledger.expenses.count == 1)
        // The snapshot copy is authoritative: it is passed first.
        #expect(ledger.expenses.first?.amount == 30)
    }

    @Test("Deleting a group drops its records and only its records")
    func removeGroupIsScoped() {
        var ledger = SplitLedger(
            expenses: [
                expense("trip-1", groupId: "trip"),
                expense("adhoc", groupId: nil)
            ],
            settlements: [
                settlement("trip-s", groupId: "trip"),
                settlement("adhoc-s", groupId: nil)
            ]
        )

        ledger.removeGroup("trip")

        #expect(ledger.expenses.map(\.id) == ["adhoc"])
        #expect(ledger.settlements.map(\.id) == ["adhoc-s"])
    }
}

// MARK: - Upsert

@Suite("Split ledger: upsert and remove")
struct SplitLedgerUpsertTests {

    @Test("An edit replaces rather than duplicates")
    func upsertReplaces() {
        var ledger = SplitLedger(expenses: [expense("e1", amount: 10, createdAt: 5)])

        ledger.upsert(expense: expense("e1", amount: 99, createdAt: 5))

        #expect(ledger.expenses.count == 1)
        #expect(ledger.expenses.first?.amount == 99)
    }

    @Test("A new record lands in date order, not merely at the front")
    func upsertOrders() {
        var ledger = SplitLedger(expenses: [
            expense("newest", createdAt: 100),
            expense("oldest", createdAt: 0)
        ])

        ledger.upsert(expense: expense("middle", createdAt: 50))

        #expect(ledger.expenses.map(\.id) == ["newest", "middle", "oldest"])
    }

    @Test("Removing takes exactly one record out")
    func removeById() {
        var ledger = SplitLedger(
            expenses: [expense("a"), expense("b")],
            settlements: [settlement("s1"), settlement("s2")]
        )

        ledger.removeExpense(id: "a")
        ledger.removeSettlement(id: "s2")

        #expect(ledger.expenses.map(\.id) == ["b"])
        #expect(ledger.settlements.map(\.id) == ["s1"])
    }
}
