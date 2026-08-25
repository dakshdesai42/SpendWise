import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - One truth
//
// THE INVARIANT THIS SUITE PINS: for any (group, viewer, currency), every
// surface that shows money — group header nets, group balance rows, the
// "Why?" explanation, the home "Settle Up" rail, friend heroes and slices,
// the Close gate, the statement's unsettled line, the Lock Screen net —
// derives from ONE ledger engine (`pairwiseLedger` → `openDebts` /
// `isGroupSettled`), in the group's OWN semantics, per currency, never
// mixed. No surface computes its own balances.

private final class OneTruthServiceStub: SplitService, @unchecked Sendable {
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
private func makeVM(_ stub: OneTruthServiceStub) -> SplitViewModel {
    SplitViewModel(
        service: stub, makeId: { UUID().uuidString },
        writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
    , snapshotStore: SnapshotStore.temporary())
}

@MainActor
private func makeGroup(
    id: String = "g1",
    members: [String],
    currency: String = "USD",
    simplify: Bool = false
) -> SplitGroup {
    var names: [String: String] = [:]
    for m in members { names[m] = m.uppercased() }
    var g = SplitGroup(
        id: id, name: "Group \(id)", memberUids: members,
        memberNames: names, createdBy: members[0], currency: currency
    )
    g.simplifyDebts = simplify
    return g
}

@MainActor
private func bill(
    _ id: String, group: String? = "g1", paidBy: String, participants: [String],
    splits: [String: Decimal], currency: String = "USD",
    settlementCurrency: String? = nil, rate: Decimal? = nil
) -> SplitExpense {
    SplitExpense(
        id: id, description: "Bill \(id)",
        amount: splits.values.reduce(0, +), currency: currency,
        paidBy: paidBy, participants: participants, splitAmounts: splits,
        groupId: group, createdBy: paidBy, createdAt: Date(),
        settlementCurrency: settlementCurrency, fxRateToSettlement: rate
    )
}

@MainActor
private func payment(
    _ id: String, group: String? = "g1", from: String, to: String,
    amount: Decimal, currency: String = "USD"
) -> SplitSettlement {
    SplitSettlement(
        id: id, fromUid: from, toUid: to, amount: amount, currency: currency,
        note: nil, groupId: group, createdBy: from, createdAt: Date(),
        settlementCurrency: currency, fxRateToSettlement: 1
    )
}

/// The viewer's per-currency nets recomputed from the engine's own debt
/// list — the reference every surface must agree with.
@MainActor
private func edgeNets(_ vm: SplitViewModel, _ g: SplitGroup, viewer: String) -> [String: Decimal] {
    var nets: [String: Decimal] = [:]
    for d in vm.openDebts(in: g) {
        if d.toUid == viewer { nets[d.currency, default: 0] += d.amount }
        if d.fromUid == viewer { nets[d.currency, default: 0] -= d.amount }
    }
    return nets.filter { $0.value != 0 }
}

// MARK: - Cross-surface agreement

@Suite("One truth: every surface, one engine")
@MainActor
struct OneTruthTests {

    // MARK: Pairwise group

    @Test("Pairwise group: header nets, rows, statement and settled badge all derive from openDebts")
    func pairwiseSurfacesAgree() async {
        let stub = OneTruthServiceStub()
        let g = makeGroup(members: ["me", "b", "c"])
        stub.allGroups = [g]
        let bills = [
            bill("e1", paidBy: "me", participants: ["me", "b"], splits: ["me": 30, "b": 30]),
            bill("e2", paidBy: "c", participants: ["me", "c"], splits: ["me": 10, "c": 10])
        ]
        stub.userExpenses = bills
        stub.groupExpensesById["g1"] = bills
        let vm = makeVM(stub)
        await vm.load(userId: "me")

        // Settled-ness and the debt list are the same reading.
        #expect(!vm.isGroupSettled(g))
        #expect(!vm.openDebts(in: g).isEmpty)
        #expect(vm.isGroupSettled(g) == vm.openDebts(in: g).isEmpty)

        // Group rows == viewer edges of the debt list, per currency.
        let expected = edgeNets(vm, g, viewer: "me")   // (+30 from b) − (10 to c)
        #expect(expected == ["USD": 20])
        var rowNets: [String: Decimal] = [:]
        for row in vm.groupBalances(g, currentUid: "me") {
            rowNets[row.currency, default: 0] += row.netBalance
        }
        #expect(rowNets == expected)

        // Header nets == per-currency sum of the same edges.
        let headerNets = vm.groupNetsByCurrency(g, currentUid: "me")
        #expect(headerNets.count == 1)
        #expect(headerNets.first?.currency == "USD")
        #expect(headerNets.first?.net == 20)

        // The statement's unsettled line is the debt list's total.
        let debtTotal = vm.openDebts(in: g)
            .filter { $0.currency == "USD" }
            .reduce(Decimal(0)) { $0 + $1.amount }
        #expect(vm.groupUnsettledTotal(g, in: "USD") == debtTotal)
        let snapshot = vm.groupLedgerSnapshot(for: g, currentUid: "me", fallbackCurrency: "USD")
        #expect(snapshot.statement.unsettled == debtTotal)
        #expect(snapshot.isSettled == vm.openDebts(in: g).isEmpty)
    }

    // MARK: Simplified group — the ring

    @Test("Fully-settled ring: every surface says square, none leaks pairwise rows")
    func settledRingIsSquareEverywhere() async {
        let stub = OneTruthServiceStub()
        let g = makeGroup(members: ["me", "b", "c"], simplify: true)
        stub.allGroups = [g]
        // me→b→c→me: every net zero, every pair open pairwise.
        let bills = [
            bill("e1", paidBy: "me", participants: ["me", "b"], splits: ["me": 100, "b": 100]),
            bill("e2", paidBy: "b", participants: ["b", "c"], splits: ["b": 100, "c": 100]),
            bill("e3", paidBy: "c", participants: ["c", "me"], splits: ["c": 100, "me": 100])
        ]
        stub.userExpenses = bills
        stub.groupExpensesById["g1"] = bills
        let vm = makeVM(stub)
        await vm.load(userId: "me")

        #expect(vm.isGroupSettled(g))
        #expect(vm.openDebts(in: g).isEmpty)
        // No surface resurrects the pairwise web:
        #expect(vm.groupBalances(g, currentUid: "me").isEmpty)          // rows
        #expect(vm.groupNetsByCurrency(g, currentUid: "me").isEmpty)    // header
        #expect(vm.friendBalances.isEmpty)                              // friend heroes
        #expect(vm.balanceBreakdown(with: "b", currentUid: "me").isEmpty)   // slices
        #expect(vm.suggestedSettlements(currentUid: "me").isEmpty)      // home rail
        #expect(vm.groupUnsettledTotal(g, in: "USD") == 0)              // statement
        #expect(vm.friendBalanceExplanation(with: "b", currentUid: "me", currency: "USD").isEmpty)
    }

    @Test("Simplified group: surfaces show the net graph, never the pairwise web")
    func simplifiedNeverLeaksPairwise() async {
        let stub = OneTruthServiceStub()
        let g = makeGroup(members: ["me", "b", "c"], simplify: true)
        stub.allGroups = [g]
        // me fronted b's 40; b fronted c's 40. Nets: me +40, b 0, c −40.
        // Pairwise would claim "b owes me 40" — the net graph says c does.
        let bills = [
            bill("e1", paidBy: "me", participants: ["me", "b"], splits: ["me": 40, "b": 40]),
            bill("e2", paidBy: "b", participants: ["b", "c"], splits: ["b": 40, "c": 40])
        ]
        stub.userExpenses = bills
        stub.groupExpensesById["g1"] = bills
        let vm = makeVM(stub)
        await vm.load(userId: "me")

        let debts = vm.openDebts(in: g)
        #expect(debts.count == 1)
        #expect(debts.first?.fromUid == "c")
        #expect(debts.first?.toUid == "me")
        #expect(debts.first?.amount == 40)

        // Rows: exactly the viewer's edge — c owes me; b appears nowhere.
        let rows = vm.groupBalances(g, currentUid: "me")
        #expect(rows.count == 1)
        #expect(rows.first?.friendUid == "c")
        #expect(rows.first?.netBalance == 40)

        // Friend surfaces: b is square with me, c owes me 40.
        #expect(vm.currencyBalances(with: "b").isEmpty)
        #expect(vm.currencyBalances(with: "c").first?.netBalance == 40)

        // Slices: the c relationship is ONE net-edge slice for this group.
        let slices = vm.balanceBreakdown(with: "c", currentUid: "me")
        #expect(slices.count == 1)
        #expect(slices.first?.groupId == "g1")
        #expect(slices.first?.net == 40)
        #expect(vm.balanceBreakdown(with: "b", currentUid: "me").isEmpty)

        // "Why?": one net-edge line that sums EXACTLY to the number on
        // screen — never pairwise docs under a net headline.
        let lines = vm.friendBalanceExplanation(with: "c", currentUid: "me", currency: "USD")
        #expect(lines.count == 1)
        #expect(lines.first?.kind == .netEdge)
        #expect(lines.reduce(Decimal(0)) { $0 + $1.amount } == 40)
        #expect(vm.friendBalanceExplanation(with: "b", currentUid: "me", currency: "USD").isEmpty)
    }

    // MARK: Multi-currency

    @Test("Multi-currency group: buckets never mix, on any surface")
    func multiCurrencyNeverMixes() async {
        let stub = OneTruthServiceStub()
        let g = makeGroup(members: ["me", "b"], currency: "USD")
        stub.allGroups = [g]
        let bills = [
            bill("e1", paidBy: "me", participants: ["me", "b"], splits: ["me": 30, "b": 30]),
            bill("e2", paidBy: "b", participants: ["me", "b"], splits: ["me": 500, "b": 500],
                 currency: "THB", settlementCurrency: "THB", rate: 1)
        ]
        stub.userExpenses = bills
        stub.groupExpensesById["g1"] = bills
        let vm = makeVM(stub)
        await vm.load(userId: "me")

        // Two open debts, one per currency — $30 b→me and ฿500 me→b.
        let debts = vm.openDebts(in: g)
        #expect(Set(debts.map(\.currency)) == ["USD", "THB"])
        #expect(!vm.isGroupSettled(g))

        // Header: two buckets, each in its own currency, never a sum.
        let nets = Dictionary(uniqueKeysWithValues:
            vm.groupNetsByCurrency(g, currentUid: "me").map { ($0.currency, $0.net) })
        #expect(nets == ["USD": 30, "THB": -500])

        // Friend surfaces carry both slices separately.
        let balances = vm.currencyBalances(with: "b")
        let byCurrency = Dictionary(uniqueKeysWithValues: balances.map { ($0.currency, $0.netBalance) })
        #expect(byCurrency == ["USD": 30, "THB": -500])

        // Statement counts ONLY its own currency.
        #expect(vm.groupUnsettledTotal(g, in: "USD") == 30)
        #expect(vm.groupUnsettledTotal(g, in: "THB") == 500)

        // The explanation for each currency sums to that currency's balance.
        for (code, expected) in ["USD": Decimal(30), "THB": Decimal(-500)] {
            let sum = vm.friendBalanceExplanation(with: "b", currentUid: "me", currency: code)
                .reduce(Decimal(0)) { $0 + $1.amount }
            #expect(sum == expected)
        }
    }

    // MARK: Ghost member

    @Test("Departed member's frozen history: header, list and guards agree")
    func ghostMemberAgreement() async {
        let stub = OneTruthServiceStub()
        // "ghost" appears in the ledger but is no longer on the roster.
        let g = makeGroup(members: ["me", "b"], simplify: true)
        stub.allGroups = [g]
        let bills = [
            bill("e1", paidBy: "me", participants: ["me", "ghost"], splits: ["me": 25, "ghost": 25])
        ]
        stub.userExpenses = bills
        stub.groupExpensesById["g1"] = bills
        let vm = makeVM(stub)
        await vm.load(userId: "me")

        // The debt list names the ghost; settled-ness sees the same seat.
        let debts = vm.openDebts(in: g)
        #expect(debts.contains { $0.fromUid == "ghost" && $0.toUid == "me" && $0.amount == 25 })
        #expect(!vm.isGroupSettled(g))
        #expect(vm.isGroupSettled(g) == debts.isEmpty)
        // The delete/remove guard reads the same engine.
        #expect(vm.memberHasOpenBalanceInGroup("ghost", group: g))
        // And the header shows the same edge.
        #expect(vm.groupNetsByCurrency(g, currentUid: "me").first?.net == 25)
    }

    // MARK: Friend balance composition

    @Test("Friend balance = viewer's group edges + ad-hoc pairwise, and the slices prove it")
    func friendBalanceComposition() async {
        let stub = OneTruthServiceStub()
        let pairwise = makeGroup(id: "g1", members: ["me", "a"])
        let simplified = makeGroup(id: "g2", members: ["me", "a", "z"], simplify: true)
        stub.allGroups = [pairwise, simplified]
        let bills = [
            // g1 (pairwise): a owes me 25.
            bill("e1", group: "g1", paidBy: "me", participants: ["me", "a"], splits: ["me": 25, "a": 25]),
            // g2 (simplified): me fronted a's 40; a fronted z's 40 → z owes me 40, a is square.
            bill("e2", group: "g2", paidBy: "me", participants: ["me", "a"], splits: ["me": 40, "a": 40]),
            bill("e3", group: "g2", paidBy: "a", participants: ["a", "z"], splits: ["a": 40, "z": 40]),
            // Ad-hoc: a owes me 5.
            bill("e4", group: nil, paidBy: "me", participants: ["me", "a"], splits: ["me": 5, "a": 5])
        ]
        stub.userExpenses = bills
        stub.groupExpensesById["g1"] = [bills[0]]
        stub.groupExpensesById["g2"] = [bills[1], bills[2]]
        let vm = makeVM(stub)
        await vm.load(userId: "me")

        // a's hero balance: 25 (g1 edge) + 0 (g2 edge — simplified!) + 5 (ad-hoc).
        #expect(vm.currencyBalances(with: "a").first?.netBalance == 30)
        // z's: the simplified group's net edge only.
        #expect(vm.currencyBalances(with: "z").first?.netBalance == 40)

        // The slices decompose the hero exactly.
        let aSlices = vm.balanceBreakdown(with: "a", currentUid: "me")
        #expect(aSlices.reduce(Decimal(0)) { $0 + $1.net } == 30)
        #expect(!aSlices.contains { $0.groupId == "g2" })   // no pairwise leak

        // And the "Why?" lines sum to the same number.
        let sum = vm.friendBalanceExplanation(with: "a", currentUid: "me", currency: "USD")
            .reduce(Decimal(0)) { $0 + $1.amount }
        #expect(sum == 30)
    }

    // MARK: The home rail

    @Test("Settle Up rail vanishes exactly when every group settles")
    func railVanishesWithTheLastDebt() async {
        let stub = OneTruthServiceStub()
        let g1 = makeGroup(id: "g1", members: ["me", "a"])
        let g2 = makeGroup(id: "g2", members: ["me", "b", "c"], simplify: true)
        stub.allGroups = [g1, g2]
        let bills = [
            bill("e1", group: "g1", paidBy: "a", participants: ["me", "a"], splits: ["me": 15, "a": 15]),
            bill("e2", group: "g2", paidBy: "me", participants: ["me", "b"], splits: ["me": 40, "b": 40]),
            bill("e3", group: "g2", paidBy: "b", participants: ["b", "c"], splits: ["b": 40, "c": 40])
        ]
        stub.userExpenses = bills
        stub.groupExpensesById["g1"] = [bills[0]]
        stub.groupExpensesById["g2"] = [bills[1], bills[2]]
        let vm = makeVM(stub)
        await vm.load(userId: "me")

        // Open: I owe a $15 (g1); c owes me $40 (g2's net graph).
        let open = vm.suggestedSettlements(currentUid: "me")
        #expect(open.count == 2)
        #expect(!vm.isGroupSettled(g1) || !vm.isGroupSettled(g2))

        // The exact engine-shaped payments land…
        stub.userSettlements = [
            payment("s1", group: "g1", from: "me", to: "a", amount: 15),
            payment("s2", group: "g2", from: "c", to: "me", amount: 40)
        ]
        stub.groupSettlementsById["g1"] = [stub.userSettlements[0]]
        stub.groupSettlementsById["g2"] = [stub.userSettlements[1]]
        await vm.load(userId: "me")

        // …and every group is settled ⟺ the rail is empty.
        #expect(vm.isGroupSettled(g1))
        #expect(vm.isGroupSettled(g2))
        #expect(vm.openDebts(in: g1).isEmpty)
        #expect(vm.openDebts(in: g2).isEmpty)
        #expect(vm.suggestedSettlements(currentUid: "me").isEmpty)
        #expect(vm.friendBalances.isEmpty)
        // The Close gate (which reads isGroupSettled + openDebts) opens too.
        #expect(vm.groupUnsettledTotal(g1, in: "USD") == 0)
        #expect(vm.groupUnsettledTotal(g2, in: "USD") == 0)
    }

    // MARK: Explanations reconcile

    @Test("Pairwise 'Why?' lines sum to the row they explain")
    func pairwiseExplanationReconciles() async {
        let stub = OneTruthServiceStub()
        let g = makeGroup(members: ["me", "b"])
        stub.allGroups = [g]
        let bills = [
            bill("e1", paidBy: "me", participants: ["me", "b"], splits: ["me": 30, "b": 30]),
            bill("e2", paidBy: "b", participants: ["me", "b"], splits: ["me": 12, "b": 12])
        ]
        let pay = payment("s1", from: "b", to: "me", amount: 10)
        stub.userExpenses = bills
        stub.userSettlements = [pay]
        stub.groupExpensesById["g1"] = bills
        stub.groupSettlementsById["g1"] = [pay]
        let vm = makeVM(stub)
        await vm.load(userId: "me")

        let row = vm.groupBalances(g, currentUid: "me").first
        #expect(row?.netBalance == 8)   // +30 − 12 − 10

        let lines = vm.balanceExplanation(
            with: "b", currentUid: "me", currency: "USD",
            scope: "g1", includeAllScopes: false
        )
        #expect(lines.reduce(Decimal(0)) { $0 + $1.amount } == row?.netBalance)

        // The simplified-group explanation reconciles the same way.
        var simplified = g
        simplified.simplifyDebts = true
        let netLines = vm.groupNetExplanation(in: simplified, currentUid: "me", currency: "USD")
        let myNet = edgeNets(vm, g, viewer: "me")["USD"] ?? 0
        #expect(netLines.reduce(Decimal(0)) { $0 + $1.amount } == myNet)
    }
}
