import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - One ledger center
//
// THE FRACTURE THIS PINS SHUT: per-user queries see only docs the user is
// on, group queries see the whole room, and the same doc can arrive from
// BOTH. If sources aren't merged through one deduping center, a settlement
// counted twice flips a settled balance into "he now owes you the same
// amount" — the exact bug a tester found. Every test here is a version of
// "all surfaces compute from the same complete truth."

private final class LedgerScopeStub: SplitService, @unchecked Sendable {
    var userExpenses: [SplitExpense] = []
    var userSettlements: [SplitSettlement] = []
    var groupExpensesById: [String: [SplitExpense]] = [:]
    var groupSettlementsById: [String: [SplitSettlement]] = [:]
    var allGroups: [SplitGroup] = []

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
    func splitExpenses(userId: String) async throws -> [SplitExpense] { userExpenses }
    func addSplitExpense(_ expense: SplitExpense) async throws {}
    func deleteSplitExpense(id: String) async throws {}
    func settlements(userId: String) async throws -> [SplitSettlement] { userSettlements }
    func addSettlement(_ settlement: SplitSettlement) async throws {}
    func deleteSettlement(id: String) async throws {}
    func groups(userId: String) async throws -> [SplitGroup] { allGroups }
    func createGroup(_ group: SplitGroup) async throws {}
    func deleteGroup(id: String) async throws {}
    func groupExpenses(groupId: String) async throws -> [SplitExpense] {
        groupExpensesById[groupId] ?? []
    }
    func groupSettlements(groupId: String) async throws -> [SplitSettlement] {
        groupSettlementsById[groupId] ?? []
    }
    func observeGroupActivity(
        userId: String, groupId: String,
        onUpdate: @escaping (SplitGroupRealtimeSnapshot) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription? { Sub() }
}

@MainActor
private func group() -> SplitGroup {
    SplitGroup(
        id: "g1",
        name: "Thailand",
        memberUids: ["me", "friend", "b", "c"],
        memberNames: ["me": "Me", "friend": "F", "b": "B", "c": "C"],
        createdBy: "me",
        currency: "THB"
    )
}

@MainActor
private func expense(_ id: String, paidBy: String, with other: String, amount: Decimal) -> SplitExpense {
    let half = amount / 2
    return SplitExpense(
        id: id, description: "Bill", amount: amount, currency: "THB",
        paidBy: paidBy, participants: [paidBy, other],
        splitAmounts: [paidBy: half, other: half],
        groupId: "g1", createdBy: paidBy, createdAt: Date()
    )
}

@MainActor
private func payment(_ id: String, from: String, to: String, amount: Decimal) -> SplitSettlement {
    SplitSettlement(
        id: id, fromUid: from, toUid: to, amount: amount, currency: "THB",
        note: nil, groupId: "g1", createdBy: from, createdAt: Date(),
        settlementCurrency: "THB", fxRateToSettlement: 1
    )
}

/// A ring of pairwise debts that cancels: A→B→C→A, every net zero.
/// Nobody has to move a rupee, but each individual pair has real history.
@MainActor
private func ringGroup(simplify: Bool) -> SplitGroup {
    var g = SplitGroup(
        id: "g1",
        name: "Thailand",
        memberUids: ["a", "b", "c"],
        memberNames: ["a": "A", "b": "B", "c": "C"],
        createdBy: "a",
        currency: "THB"
    )
    g.simplifyDebts = simplify
    return g
}

@Suite("Ring debts cancel")
@MainActor
struct RingDebtTests {

    /// THE THAILAND IMPORT: four people, every balance zero in Splitwise,
    /// and the group still listed $1,658.52 of debts under a header that
    /// said "All settled". The rows were real pairwise history that formed a
    /// closed loop — so the group owed nothing, but the screen disagreed
    /// with itself. A simplified group answers "who must still move money",
    /// and here nobody must.
    @Test("A closed ring of debts shows nothing to pay")
    func ringCancels() async {
        let stub = LedgerScopeStub()
        let g = ringGroup(simplify: true)
        stub.allGroups = [g]
        // A paid 100 for B, B paid 100 for C, C paid 100 for A.
        let bills = [
            expense("e1", paidBy: "a", with: "b", amount: 200),
            expense("e2", paidBy: "b", with: "c", amount: 200),
            expense("e3", paidBy: "c", with: "a", amount: 200)
        ]
        stub.groupExpensesById["g1"] = bills
        stub.userExpenses = bills

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "a")

        #expect(vm.openDebts(in: g).isEmpty)   // nobody owes anybody
        #expect(vm.isGroupSettled(g))          // and the header agrees
    }

    /// The two readings must never disagree — that contradiction is the bug.
    @Test("Settled-ness and the debt list always tell the same story")
    func listAgreesWithHeader() async {
        let stub = LedgerScopeStub()
        for simplify in [true, false] {
            let g = ringGroup(simplify: simplify)
            stub.allGroups = [g]
            let bills = [
                expense("e1", paidBy: "a", with: "b", amount: 200),
                expense("e2", paidBy: "b", with: "c", amount: 200),
                expense("e3", paidBy: "c", with: "a", amount: 200)
            ]
            stub.groupExpensesById["g1"] = bills
            stub.userExpenses = bills

            let vm = SplitViewModel(
                service: stub, makeId: { UUID().uuidString },
                writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
            , snapshotStore: SnapshotStore.temporary())
            await vm.load(userId: "a")
            #expect(vm.isGroupSettled(g) == vm.openDebts(in: g).isEmpty)
        }
    }

    /// THE AUTOMATIC CHECK: a group whose history is square by nets but
    /// open by pairs has been settling net-wise — it adopts simplification
    /// by itself, no settings visit. (Heals groups imported before imports
    /// became net-semantic.)
    @Test("A net-square group turns simplification on automatically")
    func netSquareGroupSelfHeals() async {
        let stub = LedgerScopeStub()
        let g = ringGroup(simplify: false)   // imported before the fix
        stub.allGroups = [g]
        // Bills alone are not evidence — the heal requires a recorded
        // payment. b paid for c, c paid for a, and a settled with b
        // CROSS-PAIR (the net-wise fingerprint): every net is zero.
        let bills = [
            expense("e1", paidBy: "b", with: "c", amount: 200),
            expense("e2", paidBy: "c", with: "a", amount: 200)
        ]
        let paid = payment("s1", from: "a", to: "b", amount: 100)
        stub.groupExpensesById["g1"] = bills
        stub.groupSettlementsById["g1"] = [paid]
        stub.userExpenses = bills
        stub.userSettlements = [paid]

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "a")

        let healed = await vm.adoptNetSettlementIfSquare(userId: "a", groupId: "g1")
        #expect(healed)
        #expect(vm.errorMessage == nil)   // a background heal never nags
        let healedGroup = vm.groups.first { $0.id == "g1" }
        #expect(healedGroup?.simplifyDebts == true)
        #expect(vm.openDebts(in: healedGroup!).isEmpty)
        // And the Split-home rail agrees: no phantom transfers from a
        // group that is square. (The ring resurfaced there once.)
        #expect(vm.suggestedSettlements(currentUid: "a").isEmpty)
    }

    @Test("The check never flips a group with a real debt")
    func realDebtNeverAutoFlips() async {
        let stub = LedgerScopeStub()
        let g = ringGroup(simplify: false)
        stub.allGroups = [g]
        // A fronts 200 for B — B genuinely owes A 100. Nets are NOT square.
        let bills = [expense("e1", paidBy: "a", with: "b", amount: 200)]
        stub.groupExpensesById["g1"] = bills
        stub.userExpenses = bills

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "a")

        let healed = await vm.adoptNetSettlementIfSquare(userId: "a", groupId: "g1")
        #expect(!healed)
        #expect(vm.groups.first { $0.id == "g1" }?.simplifyDebts != true)
    }

    @Test("Non-creators heal locally too — their screen is just as wrong")
    func nonCreatorHealsLocally() async {
        let stub = LedgerScopeStub()
        let g = ringGroup(simplify: false)   // createdBy "a"
        stub.allGroups = [g]
        let bills = [
            expense("e1", paidBy: "b", with: "c", amount: 200),
            expense("e2", paidBy: "c", with: "a", amount: 200)
        ]
        let paid = payment("s1", from: "a", to: "b", amount: 100)
        stub.groupExpensesById["g1"] = bills
        stub.groupSettlementsById["g1"] = [paid]
        stub.userExpenses = bills
        stub.userSettlements = [paid]

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "b")

        // The fingerprint lives in the ledger, which every member can see;
        // "b" adopts locally (the server write is creator-only and silent).
        let healed = await vm.adoptNetSettlementIfSquare(userId: "b", groupId: "g1")
        #expect(healed)
        #expect(vm.errorMessage == nil)
        #expect(vm.groups.first { $0.id == "g1" }?.simplifyDebts == true)
        #expect(vm.suggestedSettlements(currentUid: "b").isEmpty)
    }

    /// THE GHOST SEAT: a bill referencing someone no longer on the roster
    /// (creator edits after a member leaves) must keep that person at the
    /// debt table. Netting over the roster alone showed "not settled" with
    /// an EMPTY who-owes-who list — an accusation with no accused.
    @Test("A debt to someone who left still names them")
    func ghostMemberKeepsASeat() async {
        let stub = LedgerScopeStub()
        let g = ringGroup(simplify: true)   // roster: a, b, c
        stub.allGroups = [g]
        // "ghost" fronted a bill with "a" and was later removed from the
        // roster; the history stands.
        let bill = SplitExpense(
            id: "e1", description: "Old bill", amount: 200, currency: "THB",
            paidBy: "ghost", participants: ["ghost", "a"],
            splitAmounts: ["ghost": 100, "a": 100],
            groupId: "g1", createdBy: "ghost", createdAt: Date()
        )
        stub.groupExpensesById["g1"] = [bill]
        stub.userExpenses = [bill]

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "a")

        let debts = vm.openDebts(in: g)
        #expect(debts.count == 1)
        #expect(debts.first?.fromUid == "a")
        #expect(debts.first?.toUid == "ghost")        // the accused, named
        #expect(debts.first?.amount == 100)
        #expect(!vm.isGroupSettled(g))
        // The invariant that makes the screen trustworthy:
        #expect(vm.isGroupSettled(g) == debts.isEmpty)
    }

    /// NO GHOSTS BY CONSTRUCTION: people leave settled (guarded elsewhere),
    /// and history referencing them is FROZEN. These three doors — edit,
    /// delete bill, delete payment — were how a settled exit could be
    /// unbalanced retroactively.
    @Test("History involving someone who left is frozen")
    func departedHistoryIsFrozen() async {
        let stub = LedgerScopeStub()
        let g = ringGroup(simplify: true)   // roster: a, b, c
        stub.allGroups = [g]
        // "ghost" left settled: a bill and the payment that squared it.
        let bill = SplitExpense(
            id: "e1", description: "Old bill", amount: 200, currency: "THB",
            paidBy: "ghost", participants: ["ghost", "a"],
            splitAmounts: ["ghost": 100, "a": 100],
            groupId: "g1", createdBy: "a", createdAt: Date()
        )
        let paid = payment("s1", from: "a", to: "ghost", amount: 100)
        stub.groupExpensesById["g1"] = [bill]
        stub.groupSettlementsById["g1"] = [paid]
        stub.userExpenses = [bill]
        stub.userSettlements = [paid]

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "a")
        #expect(vm.isGroupSettled(g))   // the exit was clean

        // Door 1: editing the bill is refused.
        let edited = await vm.updateExpense(
            userId: "a", expenseId: "e1",
            description: "Rewritten", amount: 300, currency: "THB",
            paidBy: "ghost", participants: ["ghost", "a"],
            splits: ["ghost": 150, "a": 150], groupId: "g1"
        )
        #expect(!edited)
        #expect(vm.errorMessage?.contains("left the group") == true)

        // Door 2: deleting the bill is refused.
        let deleted = await vm.deleteExpense(userId: "a", expenseId: "e1")
        #expect(!deleted)
        #expect(vm.expenses.contains { $0.id == "e1" })

        // Door 3: deleting the squaring payment is refused.
        let undone = await vm.deleteSettlement(userId: "a", settlementId: "s1")
        #expect(!undone)
        #expect(vm.settlements.contains { $0.id == "s1" })

        // And through every refused door, the group stayed square.
        #expect(vm.isGroupSettled(g))
        #expect(vm.openDebts(in: g).isEmpty)
    }

    /// THE HOME-RAIL FRACTURE, pinned: a net-graph debt may have no
    /// pairwise counterpart, so reading scopes pairwise sent the payment to
    /// a friend-level leftover — friend balance cleared, group stayed open.
    /// Settling from home must land INSIDE the group and actually close it.
    @Test("Settling a net-graph debt from home clears the group")
    func homeSettleLandsInGroup() async {
        let stub = LedgerScopeStub()
        let g = ringGroup(simplify: true)
        stub.allGroups = [g]
        // b paid for c, c paid for a → nets: a −100, b +100, c 0.
        // The net graph says "a pays b 100" — a pair with NO shared bill.
        let bills = [
            expense("e1", paidBy: "b", with: "c", amount: 200),
            expense("e2", paidBy: "c", with: "a", amount: 200)
        ]
        stub.groupExpensesById["g1"] = bills
        stub.userExpenses = bills

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "a")

        // The rail suggests exactly that edge.
        let suggested = vm.suggestedSettlements(currentUid: "a")
        #expect(suggested.count == 1)
        #expect(suggested.first?.toUid == "b")

        let ok = await vm.settleWithFriend(
            userId: "a", friendUid: "b", amount: 100, currency: "THB"
        )
        #expect(ok)

        // The payment lives IN the group — not as an ad-hoc leftover…
        let payment = vm.settlements.first
        #expect(payment?.groupId == "g1")
        // …so the group actually closes, everywhere, at once.
        let after = vm.groups.first { $0.id == "g1" }!
        #expect(vm.openDebts(in: after).isEmpty)
        #expect(vm.isGroupSettled(after))
        #expect(vm.suggestedSettlements(currentUid: "a").isEmpty)
    }

    /// Simplifying must not erase a real debt — only ones that cancel.
    @Test("A genuine imbalance still shows, simplified into one transfer")
    func realDebtSurvives() async {
        let stub = LedgerScopeStub()
        let g = ringGroup(simplify: true)
        stub.allGroups = [g]
        // A fronts 200 for B and 200 for C: each owes A 100.
        let bills = [
            expense("e1", paidBy: "a", with: "b", amount: 200),
            expense("e2", paidBy: "a", with: "c", amount: 200)
        ]
        stub.groupExpensesById["g1"] = bills
        stub.userExpenses = bills

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "a")

        let debts = vm.openDebts(in: g)
        #expect(debts.count == 2)
        #expect(debts.allSatisfy { $0.toUid == "a" && $0.amount == 100 })
        #expect(!vm.isGroupSettled(g))
    }
}

@Suite("One ledger center")
@MainActor
struct OneLedgerCenterTests {

    /// THE FLIP, dead: bill and payment each arrive from BOTH the per-user
    /// query and the group query. Counted once, the pair nets to zero; a
    /// naive union would double the payment and flip the debt.
    @Test("A doc delivered by two sources is counted exactly once")
    func twoSourcesCountOnce() async {
        let stub = LedgerScopeStub()
        let g = group()
        stub.allGroups = [g]
        let bill = expense("e1", paidBy: "friend", with: "me", amount: 200)  // I owe 100
        let paid = payment("s1", from: "me", to: "friend", amount: 100)      // I settled
        stub.userExpenses = [bill]
        stub.userSettlements = [paid]
        stub.groupExpensesById["g1"] = [bill]
        stub.groupSettlementsById["g1"] = [paid]

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        #expect(vm.expenses.count == 1)
        #expect(vm.settlements.count == 1)
        // Settled means SETTLED — not "he now owes you the same amount".
        #expect(vm.groupBalances(g, currentUid: "me").isEmpty)
        #expect(vm.isGroupSettled(g))
    }

    /// Bills between OTHER members only exist in the group query. The
    /// center must carry them, or group-wide numbers (statement, close
    /// gate, between-others) run on a partial ledger.
    @Test("Bills between others enter the center via the group query")
    func othersBillsEnterTheCenter() async {
        let stub = LedgerScopeStub()
        let g = group()
        stub.allGroups = [g]
        // B paid a bill split with C — the viewer is on neither side.
        stub.groupExpensesById["g1"] = [expense("e2", paidBy: "b", with: "c", amount: 300)]

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        // The whole-room truths see it…
        #expect(!vm.isGroupSettled(g))
        let debts = vm.openDebts(in: g)
        #expect(debts.count == 1)
        #expect(debts[0].fromUid == "c" && debts[0].toUid == "b" && debts[0].amount == 150)
        // …while the viewer's own balances stay untouched.
        #expect(vm.groupBalances(g, currentUid: "me").isEmpty)
    }

    /// The reported loophole end-to-end: settle, then reload with every
    /// source overlapping — the balance must stay at zero forever.
    @Test("Settling survives reloads without flipping")
    func settleSurvivesReload() async {
        let stub = LedgerScopeStub()
        let g = group()
        stub.allGroups = [g]
        let bill = expense("e1", paidBy: "friend", with: "me", amount: 200)
        stub.userExpenses = [bill]
        stub.groupExpensesById["g1"] = [bill]

        let vm = SplitViewModel(
            service: stub, makeId: { "s1" },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")
        #expect(vm.groupBalances(g, currentUid: "me").count == 1)

        let ok = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "friend",
            amount: 100, currency: "THB", groupId: "g1"
        )
        #expect(ok)
        #expect(vm.groupBalances(g, currentUid: "me").isEmpty)

        // The server now returns the payment from BOTH scopes; reload twice.
        let recorded = payment("s1", from: "me", to: "friend", amount: 100)
        stub.userSettlements = [recorded]
        stub.groupSettlementsById["g1"] = [recorded]
        await vm.load(userId: "me")
        await vm.load(userId: "me")

        #expect(vm.settlements.count == 1)                       // never doubled
        #expect(vm.groupBalances(g, currentUid: "me").isEmpty)   // still settled
        #expect(vm.isGroupSettled(g))
    }

    /// Opening a group detail refreshes its FULL ledger through the same
    /// deduping center — same answer as load(), never a different one.
    @Test("Group-open refresh agrees with load()")
    func groupRefreshAgrees() async {
        let stub = LedgerScopeStub()
        let g = group()
        stub.allGroups = [g]
        let bill = expense("e3", paidBy: "b", with: "c", amount: 100)
        stub.groupExpensesById["g1"] = [bill]

        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")
        let fromLoad = vm.openDebts(in: g)

        await vm.refreshGroupSettlements(userId: "me", group: g)
        let fromRefresh = vm.openDebts(in: g)

        #expect(fromLoad == fromRefresh)
        #expect(vm.expenses.count == 1)   // refresh didn't duplicate the bill
    }
}
