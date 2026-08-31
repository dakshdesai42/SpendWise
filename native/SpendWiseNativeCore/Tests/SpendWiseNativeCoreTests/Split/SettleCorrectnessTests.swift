import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Settle correctness
//
// TRUST INVARIANTS. A recorded payment must:
//   1. clear the balance instantly (optimistic),
//   2. never be counted twice when the live listener delivers the same doc,
//   3. never be "un-settled" by a realtime snapshot that raced the write,
//   4. roll back cleanly (with words) when the network write fails.

// Stub whose realtime feed the tests can drive by hand.
private final class RealtimeSplitServiceStub: SplitService, @unchecked Sendable {
    var pushSnapshot: ((SplitGroupRealtimeSnapshot) -> Void)?
    var addSettlementError: Error?
    private(set) var addedSettlements: [SplitSettlement] = []

    private struct Sub: SplitRealtimeSubscription { func cancel() {} }

    func friends(userId: String) async throws -> [SplitFriend] { [] }
    func sendFriendRequest(userId: String, email: String) async throws -> SplitFriend {
        SplitFriend(friendUid: "x", displayName: "X", email: email, status: .outgoing)
    }
    func sendFriendRequest(userId: String, friendUid: String) async throws -> SplitFriend {
        SplitFriend(friendUid: friendUid, displayName: "X", email: "", status: .outgoing)
    }
    func respondToFriendRequest(userId: String, friendUid: String, accept: Bool) async throws {}
    func removeFriend(userId: String, friendUid: String) async throws {}
    func searchUsers(matching query: String, excluding userId: String) async throws -> [SplitFriend] { [] }
    func splitExpenses(userId: String) async throws -> [SplitExpense] { [] }
    func addSplitExpense(_ expense: SplitExpense) async throws {}
    func deleteSplitExpense(id: String) async throws {}
    func settlements(userId: String) async throws -> [SplitSettlement] { [] }
    func addSettlement(_ settlement: SplitSettlement) async throws {
        if let addSettlementError { throw addSettlementError }
        addedSettlements.append(settlement)
    }
    var deleteSettlementError: Error?
    private(set) var deletedSettlementIds: [String] = []
    func deleteSettlement(id: String) async throws {
        if let deleteSettlementError { throw deleteSettlementError }
        deletedSettlementIds.append(id)
    }
    func groups(userId: String) async throws -> [SplitGroup] { [] }
    func createGroup(_ group: SplitGroup) async throws {}
    func deleteGroup(id: String) async throws {}

    func observeGroupActivity(
        userId: String,
        groupId: String,
        onUpdate: @escaping (SplitGroupRealtimeSnapshot) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription? {
        pushSnapshot = onUpdate
        return Sub()
    }
}


@MainActor
private func makeGroup(id: String = "g1") -> SplitGroup {
    SplitGroup(
        id: id,
        name: "Goa Trip",
        memberUids: ["me", "friend"],
        memberNames: ["me": "Me", "friend": "Dhruvil"],
        createdBy: "me",
        currency: "THB"
    )
}

@MainActor
private func makeExpense(id: String = "e1", groupId: String = "g1") -> SplitExpense {
    SplitExpense(
        id: id,
        description: "Dinner",
        amount: 200,
        currency: "THB",
        paidBy: "friend",
        participants: ["me", "friend"],
        splitAmounts: ["me": 100, "friend": 100],
        groupId: groupId,
        createdBy: "friend",
        createdAt: Date()
    )
}

@MainActor
private func makeSettlement(id: String, groupId: String? = "g1", createdAt: Date = Date()) -> SplitSettlement {
    SplitSettlement(
        id: id,
        fromUid: "me",
        toUid: "friend",
        amount: 100,
        currency: "THB",
        note: nil,
        groupId: groupId,
        createdBy: "me",
        createdAt: createdAt,
        settlementCurrency: "THB",
        fxRateToSettlement: 1
    )
}

/// The observe pipeline applies snapshots via `Task { await MainActor.run }`;
/// tests must let those hops land before asserting.
@MainActor
private func drainMainQueue() async {
    for _ in 0..<8 { await Task.yield() }
}

@Suite("Settle correctness")
@MainActor
struct SettleCorrectnessTests {

    @Test("Recording a settlement clears the balance instantly")
    func optimisticSettleClearsBalance() async {
        let stub = RealtimeSplitServiceStub()
        let vm = SplitViewModel(service: stub, makeId: { "s1" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        let group = makeGroup()
        vm.startObservingGroup(userId: "me", group: group)
        stub.pushSnapshot?(.init(group: group, expenses: [makeExpense()], settlements: []))
        await drainMainQueue()

        #expect(vm.groupBalances(group, currentUid: "me").count == 1)

        let ok = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "friend",
            amount: 100, currency: "THB", groupId: "g1"
        )
        #expect(ok)
        #expect(vm.groupBalances(group, currentUid: "me").isEmpty)
        #expect(stub.addedSettlements.count == 1)
    }

    @Test("Listener delivering the same doc never double-counts the payment")
    func listenerRaceNeverDoubleCounts() async {
        let stub = RealtimeSplitServiceStub()
        let vm = SplitViewModel(service: stub, makeId: { "s1" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        let group = makeGroup()
        vm.startObservingGroup(userId: "me", group: group)
        stub.pushSnapshot?(.init(group: group, expenses: [makeExpense()], settlements: []))
        await drainMainQueue()

        _ = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "friend",
            amount: 100, currency: "THB", groupId: "g1"
        )
        // The live listener now delivers a snapshot CONTAINING the same doc.
        stub.pushSnapshot?(.init(
            group: group,
            expenses: [makeExpense()],
            settlements: [makeSettlement(id: "s1")]
        ))
        await drainMainQueue()

        #expect(vm.settlements.filter { $0.id == "s1" }.count == 1)
        #expect(vm.groupBalances(group, currentUid: "me").isEmpty)
    }

    @Test("A racing snapshot WITHOUT the fresh payment cannot un-settle it")
    func staleSnapshotCannotResurrectDebt() async {
        let stub = RealtimeSplitServiceStub()
        let vm = SplitViewModel(service: stub, makeId: { "s1" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        let group = makeGroup()
        vm.startObservingGroup(userId: "me", group: group)
        stub.pushSnapshot?(.init(group: group, expenses: [makeExpense()], settlements: []))
        await drainMainQueue()

        _ = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "friend",
            amount: 100, currency: "THB", groupId: "g1"
        )
        // A snapshot that raced the write arrives WITHOUT the settlement.
        stub.pushSnapshot?(.init(group: group, expenses: [makeExpense()], settlements: []))
        await drainMainQueue()

        // The fresh local payment survives the merge — the user never sees
        // their settled debt come back.
        #expect(vm.settlements.contains { $0.id == "s1" })
        #expect(vm.groupBalances(group, currentUid: "me").isEmpty)
    }

    @Test("Old local settlements do NOT survive a snapshot that dropped them")
    func staleLocalItemsDoNotHaunt() async {
        let stub = RealtimeSplitServiceStub()
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        let group = makeGroup()
        vm.startObservingGroup(userId: "me", group: group)

        // Server truth includes an OLD settlement…
        let old = makeSettlement(id: "old", createdAt: Date().addingTimeInterval(-3600))
        stub.pushSnapshot?(.init(group: group, expenses: [makeExpense()], settlements: [old]))
        await drainMainQueue()
        #expect(vm.settlements.contains { $0.id == "old" })

        // …then a later snapshot says it's gone (deleted on the server).
        stub.pushSnapshot?(.init(group: group, expenses: [makeExpense()], settlements: []))
        await drainMainQueue()
        #expect(!vm.settlements.contains { $0.id == "old" })
    }

    @Test("Network failure rolls the payment back, with words")
    func failureRollsBack() async {
        let stub = RealtimeSplitServiceStub()
        stub.addSettlementError = StubError.forced
        let vm = SplitViewModel(service: stub, makeId: { "s1" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        let group = makeGroup()
        vm.startObservingGroup(userId: "me", group: group)
        stub.pushSnapshot?(.init(group: group, expenses: [makeExpense()], settlements: []))
        await drainMainQueue()

        let ok = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "friend",
            amount: 100, currency: "THB", groupId: "g1"
        )
        #expect(!ok)
        #expect(!vm.settlements.contains { $0.id == "s1" })
        #expect(vm.groupBalances(group, currentUid: "me").count == 1)
        #expect(vm.errorMessage != nil)
    }

    // MARK: - Simplified groups: settled means NETS at zero

    /// The three-way cross: A owes B, B owes C, and — per the simplified
    /// suggestion — A pays C directly. Every PERSON nets to zero while every
    /// pairwise ledger stays crossed. The screen says "All square"; delete
    /// and leave must agree with the screen.
    @Test("Simplified group settled via the simplified graph can be deleted")
    func simplifiedGroupSettledByNets() async {
        var group = SplitGroup(
            id: "g1",
            name: "Thailand",
            memberUids: ["me", "b", "c"],
            memberNames: ["me": "Me", "b": "B", "c": "C"],
            createdBy: "me",
            currency: "THB"
        )
        group.simplifyDebts = true

        // B paid a bill for A; C paid a bill for B.
        let bPaid = SplitExpense(
            id: "e1", description: "Dinner", amount: 200, currency: "THB",
            paidBy: "b", participants: ["me", "b"],
            splitAmounts: ["me": 100, "b": 100],
            groupId: "g1", createdBy: "b", createdAt: Date()
        )
        let cPaid = SplitExpense(
            id: "e2", description: "Taxi", amount: 200, currency: "THB",
            paidBy: "c", participants: ["b", "c"],
            splitAmounts: ["b": 100, "c": 100],
            groupId: "g1", createdBy: "c", createdAt: Date()
        )
        // Simplify's suggestion: A pays C once — not A→B and B→C.
        let crossPayment = SplitSettlement(
            id: "s1", fromUid: "me", toUid: "c", amount: 100, currency: "THB",
            note: nil, groupId: "g1", createdBy: "me", createdAt: Date(),
            settlementCurrency: "THB", fxRateToSettlement: 1
        )

        let stub = RealtimeSplitServiceStub()
        let vm = SplitViewModel(service: stub, makeId: { "x" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        vm.startObservingGroup(userId: "me", group: group)
        stub.pushSnapshot?(.init(
            group: group,
            expenses: [bPaid, cPaid],
            settlements: [crossPayment]
        ))
        await drainMainQueue()

        // The screen: nobody owes anything.
        #expect(vm.groupBalances(group, currentUid: "me").isEmpty)
        // The guards must say the same.
        #expect(vm.isGroupSettled(group))
        #expect(!vm.memberHasOpenBalanceInGroup("me", group: group))

        // The SAME ledger without simplification is genuinely unsettled
        // pairwise — guards stay strict there.
        group.simplifyDebts = false
        #expect(!vm.isGroupSettled(group))
    }

    /// The Thailand bug: the VIEWER settled all their lines, but two OTHER
    /// members still owe each other. The viewer's balance list is empty —
    /// which must NOT read as "the group is settled". `openDebts` is the
    /// group-wide truth the screen shows instead.
    @Test("Viewer being square does not mean the group is settled")
    func viewerSquareButOthersOwe() async {
        let group = SplitGroup(
            id: "g1",
            name: "Thailand",
            memberUids: ["me", "b", "c"],
            memberNames: ["me": "Me", "b": "B", "c": "C"],
            createdBy: "me",
            currency: "THB"
        )
        // B paid a bill split with C only — the viewer isn't involved.
        let othersBill = SplitExpense(
            id: "e1", description: "Street food", amount: 300, currency: "THB",
            paidBy: "b", participants: ["b", "c"],
            splitAmounts: ["b": 150, "c": 150],
            groupId: "g1", createdBy: "b", createdAt: Date()
        )

        let stub = RealtimeSplitServiceStub()
        let vm = SplitViewModel(service: stub, makeId: { "x" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        vm.startObservingGroup(userId: "me", group: group)
        stub.pushSnapshot?(.init(group: group, expenses: [othersBill], settlements: []))
        await drainMainQueue()

        // The viewer's own list is empty…
        #expect(vm.groupBalances(group, currentUid: "me").isEmpty)
        // …but the group is NOT settled, and the open debt is visible.
        #expect(!vm.isGroupSettled(group))
        let debts = vm.openDebts(in: group)
        #expect(debts.count == 1)
        #expect(debts[0].fromUid == "c")
        #expect(debts[0].toUid == "b")
        #expect(debts[0].amount == 150)

        // A member records the cash payment on their behalf — group settles.
        let ok = await vm.recordSettlement(
            userId: "me", fromUid: "c", toUid: "b",
            amount: 150, currency: "THB", groupId: "g1"
        )
        #expect(ok)
        #expect(vm.isGroupSettled(group))
        #expect(vm.openDebts(in: group).isEmpty)
    }

    // MARK: - Write-path guards

    @Test("Self-payments, non-members, and absurd amounts are refused with words")
    func writeGuards() async {
        let stub = RealtimeSplitServiceStub()
        let vm = SplitViewModel(service: stub, makeId: { "s1" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        let group = makeGroup()
        vm.startObservingGroup(userId: "me", group: group)
        stub.pushSnapshot?(.init(group: group, expenses: [makeExpense()], settlements: []))
        await drainMainQueue()

        // Paying yourself forges nothing.
        #expect(!(await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "me",
            amount: 100, currency: "THB", groupId: "g1"
        )))
        // A stranger can't be a party to the group's ledger.
        #expect(!(await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "stranger",
            amount: 100, currency: "THB", groupId: "g1"
        )))
        // A fat-fingered billion never reaches the ledger.
        #expect(!(await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "friend",
            amount: 1_000_000_000, currency: "THB", groupId: "g1"
        )))
        // Nothing was written, optimistically or otherwise.
        #expect(vm.settlements.isEmpty)
        #expect(stub.addedSettlements.isEmpty)
    }

    // MARK: - Deleting a payment (the undo)

    @Test("Deleting a payment restores the balance; only the creator may")
    func deleteSettlementRestoresBalance() async {
        let stub = RealtimeSplitServiceStub()
        let vm = SplitViewModel(service: stub, makeId: { "s1" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        let group = makeGroup()
        vm.startObservingGroup(userId: "me", group: group)
        stub.pushSnapshot?(.init(group: group, expenses: [makeExpense()], settlements: []))
        await drainMainQueue()

        _ = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "friend",
            amount: 100, currency: "THB", groupId: "g1"
        )
        #expect(vm.groupBalances(group, currentUid: "me").isEmpty)

        // A THIRD PARTY may not delete it. "friend" is the recipient, so they
        // may — deliberately: both the client and `firestore.rules` allow
        // `createdBy || fromUid || toUid`, the recourse that stops a forged
        // "you paid me" record being permanent because only the forger could
        // remove it. This test used to name "friend" here, which asserted the
        // opposite of the deployed rule.
        #expect(!(await vm.deleteSettlement(userId: "stranger", settlementId: "s1")))
        #expect(vm.settlements.contains { $0.id == "s1" })

        // The other party on the payment may, and so may I.
        #expect(await vm.deleteSettlement(userId: "me", settlementId: "s1"))
        #expect(!vm.settlements.contains { $0.id == "s1" })
        #expect(vm.groupBalances(group, currentUid: "me").count == 1)
        #expect(stub.deletedSettlementIds == ["s1"])

        // A racing snapshot still carrying the doc must NOT resurrect it.
        stub.pushSnapshot?(.init(
            group: group,
            expenses: [makeExpense()],
            settlements: [makeSettlement(id: "s1")]
        ))
        await drainMainQueue()
        #expect(!vm.settlements.contains { $0.id == "s1" })
    }

    @Test("Failed delete rolls the payment back, with words")
    func deleteFailureRollsBack() async {
        let stub = RealtimeSplitServiceStub()
        let vm = SplitViewModel(service: stub, makeId: { "s1" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        let group = makeGroup()
        vm.startObservingGroup(userId: "me", group: group)
        stub.pushSnapshot?(.init(group: group, expenses: [makeExpense()], settlements: []))
        await drainMainQueue()

        _ = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "friend",
            amount: 100, currency: "THB", groupId: "g1"
        )
        stub.deleteSettlementError = StubError.forced
        #expect(!(await vm.deleteSettlement(userId: "me", settlementId: "s1")))
        #expect(vm.settlements.contains { $0.id == "s1" })          // restored
        #expect(vm.groupBalances(group, currentUid: "me").isEmpty)  // still settled
        #expect(vm.errorMessage != nil)
    }
}
