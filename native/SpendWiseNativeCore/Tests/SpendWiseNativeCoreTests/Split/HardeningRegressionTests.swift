import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Hardening regressions
//
// Every test here pins a REAL shipped bug from the July 2026 hardening pass.
// They exist so none of these can silently return:
//   1. A settle that spans several ledgers landing HALF-recorded.
//   2. A slice aimed at a dead group bouncing the whole settle ("permission
//      denied") instead of folding into a friend-level payment.
//   3. The same real-world payment recorded twice (both parties logging it)
//      overshooting and FLIPPING the balance.
//   4. Deleting a group leaving its docs behind to resurrect phantom debts.
//   5. Group balances summing across currencies (฿ + $ as one number).
//   6. The simplifier producing more payments than provably necessary.
//   7. Import dates at midnight UTC shifting a calendar day west of
//      Greenwich; ambiguous slashed dates guessed silently.

private final class HardeningServiceStub: SplitService, @unchecked Sendable {
    var cannedFriends: [SplitFriend] = []
    var cannedExpenses: [SplitExpense] = []
    var cannedSettlements: [SplitSettlement] = []
    var cannedGroups: [SplitGroup] = []

    var addSettlementsError: Error?
    private(set) var addedSettlements: [SplitSettlement] = []
    private(set) var deletedGroupIds: [String] = []

    func friends(userId: String) async throws -> [SplitFriend] { cannedFriends }
    func sendFriendRequest(userId: String, email: String) async throws -> SplitFriend {
        SplitFriend(friendUid: "x", displayName: "X", email: email, status: .outgoing)
    }
    func sendFriendRequest(userId: String, friendUid: String) async throws -> SplitFriend {
        SplitFriend(friendUid: friendUid, displayName: "X", email: "", status: .outgoing)
    }
    func respondToFriendRequest(userId: String, friendUid: String, accept: Bool) async throws {}
    func removeFriend(userId: String, friendUid: String) async throws {}
    func searchUsers(matching query: String, excluding userId: String) async throws -> [SplitFriend] { [] }
    func splitExpenses(userId: String) async throws -> [SplitExpense] { cannedExpenses }
    func addSplitExpense(_ expense: SplitExpense) async throws {}
    func deleteSplitExpense(id: String) async throws {}
    func settlements(userId: String) async throws -> [SplitSettlement] { cannedSettlements }
    func addSettlement(_ settlement: SplitSettlement) async throws {
        if let addSettlementsError { throw addSettlementsError }
        addedSettlements.append(settlement)
    }
    func addSettlements(_ settlements: [SplitSettlement]) async throws {
        // Mirrors the Firestore batch: all-or-nothing, nothing recorded on throw.
        if let addSettlementsError { throw addSettlementsError }
        addedSettlements.append(contentsOf: settlements)
    }
    func groups(userId: String) async throws -> [SplitGroup] { cannedGroups }
    func createGroup(_ group: SplitGroup) async throws {}
    func deleteGroup(id: String) async throws { deletedGroupIds.append(id) }
}


@MainActor
private func makeGroup(
    id: String,
    members: [String] = ["me", "friend"],
    currency: String = "USD",
    simplify: Bool? = nil
) -> SplitGroup {
    SplitGroup(
        id: id,
        name: "Group \(id)",
        memberUids: members,
        memberNames: [:],
        createdBy: "me",
        currency: currency,
        simplifyDebts: simplify
    )
}

/// friend paid `amount`, split evenly with me → I owe friend amount/2.
@MainActor
private func makeExpense(
    id: String,
    amount: Decimal,
    currency: String = "USD",
    groupId: String?,
    paidBy: String = "friend",
    participants: [String] = ["me", "friend"]
) -> SplitExpense {
    let share = amount / Decimal(participants.count)
    return SplitExpense(
        id: id,
        description: "Bill \(id)",
        amount: amount,
        currency: currency,
        paidBy: paidBy,
        participants: participants,
        splitAmounts: Dictionary(uniqueKeysWithValues: participants.map { ($0, share) }),
        groupId: groupId,
        createdBy: paidBy,
        createdAt: Date()
    )
}

@MainActor
private func makeSettlement(
    id: String,
    fromUid: String = "me",
    toUid: String = "friend",
    amount: Decimal,
    currency: String = "USD",
    groupId: String? = nil,
    createdAt: Date = Date()
) -> SplitSettlement {
    SplitSettlement(
        id: id,
        fromUid: fromUid,
        toUid: toUid,
        amount: amount,
        currency: currency,
        note: nil,
        groupId: groupId,
        createdBy: fromUid,
        createdAt: createdAt,
        settlementCurrency: currency,
        fxRateToSettlement: 1
    )
}

@Suite("Hardening regressions")
@MainActor
struct HardeningRegressionTests {

    // MARK: 1. All-or-nothing settle

    @Test("A failed multi-ledger settle leaves NOTHING recorded")
    func settleAcrossLedgersIsAllOrNothing() async {
        let stub = HardeningServiceStub()
        stub.cannedGroups = [makeGroup(id: "g1"), makeGroup(id: "g2")]
        stub.cannedExpenses = [
            makeExpense(id: "e1", amount: 100, groupId: "g1"),   // I owe 50 in g1
            makeExpense(id: "e2", amount: 60, groupId: "g2"),    // I owe 30 in g2
        ]
        let vm = SplitViewModel(service: stub, makeId: { UUID().uuidString }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")
        let balancesBefore = vm.friendBalances

        stub.addSettlementsError = StubError.forced
        let ok = await vm.settleWithFriend(
            userId: "me", friendUid: "friend", amount: 80, currency: "USD"
        )

        #expect(!ok)
        #expect(stub.addedSettlements.isEmpty)                  // server got nothing
        #expect(vm.settlements.isEmpty)                         // local rolled back fully
        #expect(vm.friendBalances == balancesBefore)            // balance untouched
        #expect(vm.errorMessage != nil)                         // and it SAYS so
    }

    @Test("A successful multi-ledger settle lands every slice in one batch")
    func settleAcrossLedgersLandsAtomically() async {
        let stub = HardeningServiceStub()
        stub.cannedGroups = [makeGroup(id: "g1"), makeGroup(id: "g2")]
        stub.cannedExpenses = [
            makeExpense(id: "e1", amount: 100, groupId: "g1"),
            makeExpense(id: "e2", amount: 60, groupId: "g2"),
        ]
        let vm = SplitViewModel(service: stub, makeId: { UUID().uuidString }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let ok = await vm.settleWithFriend(
            userId: "me", friendUid: "friend", amount: 80, currency: "USD"
        )

        #expect(ok)
        #expect(stub.addedSettlements.count == 2)               // 50 into g1, 30 into g2
        #expect(vm.friendBalances.filter { $0.netBalance != 0 }.isEmpty)
    }

    // MARK: 2. Orphaned scopes fold to friend level

    @Test("Debt living in a deleted group settles at friend level, not permission-denied")
    func orphanedScopeSettlesAsFriendLevel() async {
        let stub = HardeningServiceStub()
        // The expense references a group that no longer exists — the classic
        // orphan left by a group deleted on another device.
        stub.cannedExpenses = [makeExpense(id: "e1", amount: 125, groupId: "ghost-group")]
        let vm = SplitViewModel(service: stub, makeId: { UUID().uuidString }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let ok = await vm.settleWithFriend(
            userId: "me", friendUid: "friend", amount: 62.50, currency: "USD"
        )

        #expect(ok)
        #expect(stub.addedSettlements.count == 1)
        #expect(stub.addedSettlements.first?.groupId == nil)    // friend-level, writable
        #expect(vm.friendBalances.filter { $0.netBalance != 0 }.isEmpty)
    }

    // MARK: 3. Both-sides double entry

    @Test("An identical payment from minutes ago refuses to record again")
    func bothSidesDoubleEntryIsRefused() async {
        let stub = HardeningServiceStub()
        stub.cannedExpenses = [makeExpense(id: "e1", amount: 250, groupId: nil)]
        // My friend already recorded this handover two minutes ago.
        stub.cannedSettlements = [makeSettlement(
            id: "prior", fromUid: "me", toUid: "friend", amount: 125,
            createdAt: Date().addingTimeInterval(-120)
        )]
        let vm = SplitViewModel(service: stub, makeId: { UUID().uuidString }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let ok = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "friend", amount: 125, currency: "USD"
        )

        #expect(!ok)
        #expect(stub.addedSettlements.isEmpty)
        #expect(vm.settlements.count == 1)                      // still just the original
        #expect(vm.errorMessage?.contains("already recorded") == true)
    }

    @Test("Duplicate clusters flag the retry pair, never monthly repeats")
    func duplicateDetectionFlagsEchoesOnly() async {
        let stub = HardeningServiceStub()
        let now = Date()
        stub.cannedSettlements = [
            // Retry double: same payment, 3 minutes apart.
            makeSettlement(id: "d1", amount: 62.50, createdAt: now.addingTimeInterval(-33 * 60)),
            makeSettlement(id: "d2", amount: 62.50, createdAt: now.addingTimeInterval(-30 * 60)),
            // Legit monthly repeats: identical rent, 32 days apart.
            makeSettlement(id: "m1", amount: 800, createdAt: now.addingTimeInterval(-32 * 86_400)),
            makeSettlement(id: "m2", amount: 800, createdAt: now),
        ]
        let vm = SplitViewModel(service: stub, makeId: { UUID().uuidString }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let clusters = vm.suspectedDuplicatePayments(currentUid: "me")
        #expect(clusters.count == 1)
        #expect(clusters.first?.keep.id == "d1")                // first record kept
        #expect(clusters.first?.duplicates.map(\.id) == ["d2"]) // echo offered for removal
    }

    // MARK: 4. Deleting a group deletes its ledger locally

    @Test("Deleting a settled group purges its docs — no phantom pairwise debts")
    func deleteGroupPurgesLocalLedger() async {
        let stub = HardeningServiceStub()
        stub.cannedGroups = [makeGroup(id: "g1", simplify: true)]
        stub.cannedExpenses = [makeExpense(id: "e1", amount: 100, groupId: "g1")]
        // Settled: my 50 share paid back.
        stub.cannedSettlements = [makeSettlement(id: "s1", amount: 50, groupId: "g1")]
        let vm = SplitViewModel(service: stub, makeId: { UUID().uuidString }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let ok = await vm.deleteGroup(userId: "me", groupId: "g1")

        #expect(ok)
        #expect(vm.groups.isEmpty)
        #expect(vm.expenses.isEmpty)                            // ledger went WITH the group
        #expect(vm.settlements.isEmpty)
        #expect(vm.friendBalances.filter { $0.netBalance != 0 }.isEmpty)
    }

    // MARK: 5. Currencies never sum

    @Test("Group balances are per-currency rows, never a cross-currency sum")
    func groupBalancesNeverMixCurrencies() async {
        let stub = HardeningServiceStub()
        let group = makeGroup(id: "g1", currency: "USD")
        stub.cannedGroups = [group]
        stub.cannedExpenses = [
            makeExpense(id: "thb", amount: 1000, currency: "THB", groupId: "g1"),
            makeExpense(id: "usd", amount: 30, currency: "USD", groupId: "g1"),
        ]
        let vm = SplitViewModel(service: stub, makeId: { UUID().uuidString }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let rows = vm.groupBalances(group, currentUid: "me")
        #expect(rows.count == 2)
        #expect(Set(rows.map(\.currency)) == ["THB", "USD"])
        #expect(rows.first { $0.currency == "THB" }?.netBalance == -500)
        #expect(rows.first { $0.currency == "USD" }?.netBalance == -15)
    }

    // MARK: 6. Simplifier optimality

    @Test("Hidden zero-sum pockets settle in fewer than people-minus-one payments")
    func simplifierFindsHiddenPockets() {
        // Two independent pockets, no exact twins: {+6, −4, −2} and {+7, −5, −2}.
        let transfers = SettlementSuggestionCalculator.suggestTransfers(netPositions: [
            "a": 6, "b": -4, "c": -2, "d": 7, "e": -5, "f": -2,
        ])
        #expect(transfers.count == 4)                           // n−1 would be 5
        // Nets preserved exactly.
        var residual: [String: Decimal] = ["a": 6, "b": -4, "c": -2, "d": 7, "e": -5, "f": -2]
        for t in transfers {
            residual[t.fromUid, default: 0] += t.amount
            residual[t.toUid, default: 0] -= t.amount
        }
        #expect(residual.values.allSatisfy { abs(($0 as NSDecimalNumber).doubleValue) < 0.01 })
    }

    @Test("Small creditors collect from ONE person when a covering debtor exists")
    func simplifierConsolidatesSmallPositions() {
        // The Thailand numbers: I'm owed 399.25; Shreyank's 858.75 covers it whole.
        let transfers = SettlementSuggestionCalculator.suggestTransfers(netPositions: [
            "me": 399.25, "dhruvil": 571.25, "abhi": -111.75, "shreyank": -858.75,
        ])
        #expect(transfers.count == 3)
        let incomingToMe = transfers.filter { $0.toUid == "me" }
        #expect(incomingToMe.count == 1)
        #expect(incomingToMe.first?.amount == Decimal(string: "399.25"))
    }

    // MARK: 7. Import dates

    @Test("Import dates land at noon UTC so no timezone shifts the calendar day")
    func importDatesAreNoonUTC() {
        let parsed = SplitwiseImporter.parseDateDetailed("2026-03-04")
        #expect(parsed != nil)
        #expect(parsed?.ambiguousDayMonth == false)             // ISO is never ambiguous
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: parsed!.date)
        #expect(parts.year == 2026 && parts.month == 3 && parts.day == 4)
        #expect(parts.hour == 12)
    }

    @Test("Ambiguous slashed dates read day-first AND carry the warning flag")
    func ambiguousSlashedDatesAreDayFirstWithFlag() {
        let parsed = SplitwiseImporter.parseDateDetailed("03/04/2026")
        #expect(parsed?.ambiguousDayMonth == true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.month, .day], from: parsed!.date)
        #expect(parts.day == 3 && parts.month == 4)             // 3 April, day-first

        // Same day and month — nothing to confuse.
        #expect(SplitwiseImporter.parseDateDetailed("04/04/2026")?.ambiguousDayMonth == false)
        // Day above 12 — only one reading exists.
        #expect(SplitwiseImporter.parseDateDetailed("26/06/2026")?.ambiguousDayMonth == false)
    }
}
