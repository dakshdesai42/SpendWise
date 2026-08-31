import Foundation
import Testing
@testable import SpendWiseNativeCore

struct SplitBalanceCalculatorTests {
    private func expense(
        id: String = UUID().uuidString,
        amount: Decimal,
        paidBy: String,
        participants: [String],
        splits: [String: Decimal]? = nil
    ) -> SplitExpense {
        SplitExpense(
            id: id, description: "test", amount: amount, currency: "USD",
            paidBy: paidBy, participants: participants,
            splitAmounts: splits ?? SplitExpense.equalSplit(amount: amount, participants: participants, payer: paidBy, currencyCode: "USD"),
            createdBy: paidBy
        )
    }

    @Test
    func equalSplitSumsExactlyToTotalWithRemainderToPayer() {
        // 100 / 3 = 33.33 each, remainder 0.01 to the payer.
        let splits = SplitExpense.equalSplit(amount: 100, participants: ["a", "b", "c"], payer: "a", currencyCode: "USD")
        #expect(splits.values.reduce(Decimal(0), +) == 100)
        #expect(splits["b"] == Decimal(string: "33.33"))
        #expect(splits["c"] == Decimal(string: "33.33"))
        #expect(splits["a"] == Decimal(string: "33.34"))
    }

    @Test
    func forgedNegativeSharesAndSettlementsCannotMoveBalances() {
        // A tampered client stores a negative share to fake "victim owes me",
        // and a negative settlement "from victim" to fake a debt. Both must
        // be inert: rules block what they can, the calculator clamps the rest.
        let forgedExpense = SplitExpense(
            id: "f1", description: "forged", amount: 500, currency: "USD",
            paidBy: "victim", participants: ["victim", "attacker"],
            splitAmounts: ["attacker": -500, "victim": 1000], createdBy: "attacker"
        )
        let forgedSettlement = SplitSettlement(
            id: "s1", fromUid: "victim", toUid: "attacker", amount: -1000,
            currency: "USD", createdBy: "attacker"
        )

        let attackerView = SplitBalanceCalculator.balances(
            currentUid: "attacker",
            expenses: [forgedExpense],
            settlements: [forgedSettlement]
        )
        // The attacker gains nothing: no positive balance owed to them.
        #expect((attackerView["victim"] ?? 0) <= 0)

        let victimView = SplitBalanceCalculator.balances(
            currentUid: "victim",
            expenses: [forgedExpense],
            settlements: [forgedSettlement]
        )
        // And the victim never sees a debt they didn't incur.
        #expect((victimView["attacker"] ?? 0) >= 0)
    }

    @Test
    func payerIsOwedOthersShares() {
        // Me pays 90 split equally among me, b, c → b and c each owe me 30.
        let balances = SplitBalanceCalculator.balances(
            currentUid: "me",
            expenses: [expense(amount: 90, paidBy: "me", participants: ["me", "b", "c"])],
            settlements: []
        )
        #expect(balances["b"] == 30)
        #expect(balances["c"] == 30)
        #expect(SplitBalanceCalculator.totalOwedToYou(balances) == 60)
    }

    @Test
    func participantOwesPayer() {
        // b paid 40, split me/b → I owe b 20 (negative).
        let balances = SplitBalanceCalculator.balances(
            currentUid: "me",
            expenses: [expense(amount: 40, paidBy: "b", participants: ["me", "b"])],
            settlements: []
        )
        #expect(balances["b"] == -20)
        #expect(SplitBalanceCalculator.totalYouOwe(balances) == 20)
    }

    @Test
    func settlementsReduceDebts() {
        // I owe b 20, then I pay b 20 → square.
        let balances = SplitBalanceCalculator.balances(
            currentUid: "me",
            expenses: [expense(amount: 40, paidBy: "b", participants: ["me", "b"])],
            settlements: [SplitSettlement(id: "s1", fromUid: "me", toUid: "b", amount: 20, currency: "USD", createdBy: "me")]
        )
        #expect(balances["b"] == nil) // zero balances are dropped
    }

    @Test
    func crossDebtsNetOut() {
        // I paid 30 (b owes 15); b paid 10 (I owe 5) → b owes me net 10.
        let balances = SplitBalanceCalculator.balances(
            currentUid: "me",
            expenses: [
                expense(amount: 30, paidBy: "me", participants: ["me", "b"]),
                expense(amount: 10, paidBy: "b", participants: ["me", "b"])
            ],
            settlements: []
        )
        #expect(balances["b"] == 10)
    }

    @Test
    func suggestedTransfersSettleEverything() {
        // a is owed 30; b owes 10, c owes 20.
        let transfers = SettlementSuggestionCalculator.suggestTransfers(netPositions: [
            "a": 30, "b": -10, "c": -20
        ])
        #expect(transfers.count == 2)
        #expect(transfers.allSatisfy { $0.toUid == "a" })
        #expect(transfers.reduce(Decimal(0)) { $0 + $1.amount } == 30)
    }

    @Test
    func transfersNeverExceedPeopleMinusOne() {
        let transfers = SettlementSuggestionCalculator.suggestTransfers(netPositions: [
            "a": 25, "b": 5, "c": -10, "d": -20
        ])
        #expect(transfers.count <= 3)
        // Conservation: total moved equals total owed.
        #expect(transfers.reduce(Decimal(0)) { $0 + $1.amount } == 30)
    }
}
