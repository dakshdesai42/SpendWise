import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - The dust floor belongs to the currency
//
// SplitBalanceCalculator and SettlementSuggestionCalculator were moved off a
// hardcoded 0.01 onto SupportedCurrencies.smallestUnit(for:). The ledger
// engine in SplitViewModel — openDebts / isGroupSettled / simplifiedDebts /
// ledgerParticipants / memberHasOpenBalanceInGroup — was not, so the engine
// and the matcher disagreed about what counts as an open position.
//
// In yen that disagreement stranded groups: a trip paid off to the last
// payable yen left FX dust the matcher dropped (floor ¥1) and the engine
// kept (floor 0.01), so the debt list went empty while isGroupSettled stayed
// false — and Close Trip, delete-group and remove-member all refused
// forever over a debt no payment could clear. Three-decimal currencies broke
// the other way: 0.01 is TEN fils, so real KWD debts were erased.
//
// Every currency-family assumption in the engine is pinned here. The
// existing OneLedgerCenterTests ask the same invariants in THB (2 decimals);
// these ask them where the minor unit is not two.

private final class ProbeStub: SplitService, @unchecked Sendable {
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

@Suite("Dust floors follow the currency")
@MainActor
struct ZeroDecimalLedgerTests {

    /// Tokyo trip. The group settles in YEN; the dinner was charged in USD,
    /// so b's share converts to ¥746.85 — a figure with a fractional yen in
    /// it, which is what every FX-converted share looks like. `a` then pays
    /// the only amount a human can actually wire in yen: ¥747.
    ///
    /// The trip is over and everyone is square to the last payable unit.
    /// ¥0.15 of conversion dust is left in the ledger.
    private func tokyoGroup(simplify: Bool) -> SplitGroup {
        var g = SplitGroup(
            id: "g1",
            name: "Tokyo",
            memberUids: ["a", "b"],
            memberNames: ["a": "A", "b": "B"],
            createdBy: "a",
            currency: "JPY"
        )
        g.simplifyDebts = simplify
        return g
    }

    private func tokyoLedger() -> (expenses: [SplitExpense], settlements: [SplitSettlement]) {
        // $10.00 dinner b paid for both, group settles in JPY at 149.37.
        let dinner = SplitExpense(
            id: "e1", description: "Dinner", amount: 10, currency: "USD",
            paidBy: "b", participants: ["a", "b"],
            splitAmounts: ["a": 5, "b": 5],
            groupId: "g1", createdBy: "b", createdAt: Date(),
            settlementCurrency: "JPY", fxRateToSettlement: Decimal(string: "149.37")
        )
        // a settles the whole thing in real yen.
        let paid = SplitSettlement(
            id: "s1", fromUid: "a", toUid: "b", amount: 747, currency: "JPY",
            note: nil, groupId: "g1", createdBy: "a", createdAt: Date(),
            settlementCurrency: "JPY", fxRateToSettlement: 1
        )
        return ([dinner], [paid])
    }

    private func loadedViewModel(_ g: SplitGroup) async -> SplitViewModel {
        let stub = ProbeStub()
        let (bills, paid) = tokyoLedger()
        stub.allGroups = [g]
        stub.groupExpensesById["g1"] = bills
        stub.groupSettlementsById["g1"] = paid
        stub.userExpenses = bills
        stub.userSettlements = paid
        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "a")
        // `load` fans the per-group ledger fetches out concurrently, so the
        // group's bills are not necessarily merged by the time it returns. In
        // isolation they always are; under full-suite load they are not, and
        // the probe then reads an empty ledger and calls the trip settled.
        await settle { !vm.expenses.isEmpty }
        return vm
    }

    /// The invariant OneLedgerCenterTests pins in THB, asked in JPY.
    @Test("Settled-ness and the debt list tell the same story in yen")
    func headerAgreesWithListInYen() async {
        for simplify in [true, false] {
            let g = tokyoGroup(simplify: simplify)
            let vm = await loadedViewModel(g)
            #expect(
                vm.isGroupSettled(g) == vm.openDebts(in: g).isEmpty,
                "simplifyDebts=\(simplify): settled=\(vm.isGroupSettled(g)) debts=\(vm.openDebts(in: g))"
            )
        }
    }

    /// The consequence, stated as the user meets it: the trip is paid off to
    /// the last yen, the screen shows nothing outstanding, and Close Trip /
    /// delete-group refuse forever because the gate reads isGroupSettled.
    @Test("A yen trip paid to the last payable unit can be closed")
    func paidOffYenTripCanClose() async {
        let g = tokyoGroup(simplify: true)
        let vm = await loadedViewModel(g)
        #expect(vm.openDebts(in: g).isEmpty, "nothing left to pay")
        #expect(vm.isGroupSettled(g), "so the group must be closable")

        // Every exit from the group reads that same gate.
        let deleted = await vm.deleteGroup(userId: "a", groupId: "g1")
        #expect(deleted, "and deletable: \(vm.errorMessage ?? "no error")")
    }

    /// Three-decimal currencies fail the other way: the engine's 0.01 floor
    /// is TEN TIMES the smallest payable unit, so real fils-level debts are
    /// erased from the group ledger.
    @Test("A five-fils debt survives in the group ledger")
    func filsDebtSurvives() async {
        var g = SplitGroup(
            id: "g1", name: "Kuwait", memberUids: ["a", "b"],
            memberNames: ["a": "A", "b": "B"], createdBy: "a", currency: "KWD"
        )
        g.simplifyDebts = false
        let bill = SplitExpense(
            id: "e1", description: "Chai", amount: Decimal(string: "0.010")!,
            currency: "KWD", paidBy: "b", participants: ["a", "b"],
            splitAmounts: ["a": Decimal(string: "0.005")!, "b": Decimal(string: "0.005")!],
            groupId: "g1", createdBy: "b", createdAt: Date(),
            settlementCurrency: "KWD", fxRateToSettlement: 1
        )
        let stub = ProbeStub()
        stub.allGroups = [g]
        stub.groupExpensesById["g1"] = [bill]
        stub.userExpenses = [bill]
        let vm = SplitViewModel(
            service: stub, makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "a")
        // `load` fans the per-group ledger fetches out concurrently, so the
        // group's bills are not necessarily merged by the time it returns. In
        // isolation they always are; under full-suite load they are not, and
        // the probe then reads an empty ledger and calls the trip settled.
        await settle { !vm.expenses.isEmpty }

        // 5 fils is a real, payable debt in KWD.
        #expect(!vm.openDebts(in: g).isEmpty, "a owes b 0.005 KWD")
        #expect(!vm.isGroupSettled(g), "so the group is not settled")
    }
}
