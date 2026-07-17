import Foundation
import Testing
@testable import SpendWiseNativeCore

/// Multicurrency split: original amounts are kept forever; balance math runs
/// in each ledger's settlement currency using a FROZEN rate; balances are
/// never summed across currencies without a live cross-rate.
struct MultiCurrencySplitTests {
    private func expense(
        id: String = UUID().uuidString,
        amount: Decimal,
        currency: String,
        paidBy: String,
        participants: [String],
        splits: [String: Decimal],
        groupId: String? = nil,
        settlementCurrency: String? = nil,
        rate: Decimal? = nil
    ) -> SplitExpense {
        SplitExpense(
            id: id, description: "x", amount: amount, currency: currency,
            paidBy: paidBy, participants: participants, splitAmounts: splits,
            groupId: groupId, createdBy: paidBy,
            settlementCurrency: settlementCurrency, fxRateToSettlement: rate
        )
    }

    // MARK: - Model helpers

    @Test
    func resolvedHelpersFallBackToOriginalCurrencyAndRateOne() {
        let e = expense(amount: 100, currency: "USD", paidBy: "me",
                        participants: ["me", "b"], splits: ["me": 50, "b": 50])
        #expect(e.resolvedSettlementCurrency == "USD")
        #expect(e.resolvedRate == 1)
        #expect(e.settlementAmount == 100)
        #expect(e.settlementShare(for: "b") == 50)
    }

    @Test
    func invalidRateClampsToOne() {
        let e = expense(amount: 100, currency: "USD", paidBy: "me",
                        participants: ["me", "b"], splits: ["me": 50, "b": 50],
                        settlementCurrency: "USD", rate: 0)
        #expect(e.resolvedRate == 1)
    }

    // MARK: - Conversion

    @Test
    func frozenRateConvertsSharesIntoSettlementCurrency() {
        // $100 dinner, group settles in INR at 80 → ₹8000; b's ₹4000 share.
        let e = expense(amount: 100, currency: "USD", paidBy: "me",
                        participants: ["me", "b"], splits: ["me": 50, "b": 50],
                        settlementCurrency: "INR", rate: 80)
        #expect(e.settlementAmount == 8000)
        #expect(e.settlementShare(for: "b") == 4000)

        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "me", expenses: [e], settlements: [])
        #expect(byCurrency["INR"]?["b"] == 4000)
        #expect(byCurrency["USD"] == nil)
    }

    @Test
    func mixedCurrencyExpensesStayInSeparateBuckets() {
        // Ad-hoc splits keep their own currency — never force-converted.
        let inr = expense(id: "i", amount: 12000, currency: "INR", paidBy: "me",
                          participants: ["me", "b"], splits: ["me": 6000, "b": 6000])
        let usd = expense(id: "u", amount: 80, currency: "USD", paidBy: "me",
                          participants: ["me", "b"], splits: ["me": 40, "b": 40])
        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "me", expenses: [inr, usd], settlements: [])
        #expect(byCurrency["INR"]?["b"] == 6000)
        #expect(byCurrency["USD"]?["b"] == 40)
        #expect(byCurrency.keys.count == 2)
    }

    @Test
    func groupNormalizesMixedCurrencyExpensesToGroupCurrency() {
        // A trip group settling in INR: both expenses snapshot INR.
        // Hotel ₹12,000 (b owes me ₹6,000); dinner $80 paid by b at rate 80
        // (I owe b $40 = ₹3,200) → net: b owes me ₹2,800, all in INR.
        let hotel = expense(id: "h", amount: 12000, currency: "INR", paidBy: "me",
                            participants: ["me", "b"], splits: ["me": 6000, "b": 6000],
                            groupId: "g", settlementCurrency: "INR", rate: 1)
        let dinner = expense(id: "d", amount: 80, currency: "USD", paidBy: "b",
                             participants: ["me", "b"], splits: ["me": 40, "b": 40],
                             groupId: "g", settlementCurrency: "INR", rate: 80)
        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "me", expenses: [hotel, dinner], settlements: [])
        #expect(byCurrency.keys.count == 1)
        #expect(byCurrency["INR"]?["b"] == 2800)
    }

    @Test
    func settlementConvertsAtItsOwnFrozenRate() {
        // b owes me ₹4,000 (from a $50 share at 80). b repays $50 recorded at
        // rate 80 → ₹4,000 → settled.
        let e = expense(amount: 100, currency: "USD", paidBy: "me",
                        participants: ["me", "b"], splits: ["me": 50, "b": 50],
                        settlementCurrency: "INR", rate: 80)
        let repay = SplitSettlement(
            id: "s", fromUid: "b", toUid: "me", amount: 50, currency: "USD",
            createdBy: "b", settlementCurrency: "INR", fxRateToSettlement: 80)
        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "me", expenses: [e], settlements: [repay])
        #expect((byCurrency["INR"]?["b"] ?? 0) == 0)
    }

    // MARK: - Simplification & safety

    @Test
    func simplificationStampsTheCurrency() {
        let transfers = SettlementSuggestionCalculator.suggestTransfers(
            netPositions: ["a": 30, "b": -30], currency: "EUR")
        #expect(transfers.count == 1)
        #expect(transfers.first?.currency == "EUR")
        #expect(transfers.first?.amount == 30)
    }

    @Test
    func forgedNegativeSharesStayInertAfterConversion() {
        let forged = expense(amount: 500, currency: "USD", paidBy: "victim",
                             participants: ["victim", "attacker"],
                             splits: ["attacker": -500, "victim": 1000],
                             settlementCurrency: "INR", rate: 80)
        let attackerView = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "attacker", expenses: [forged], settlements: [])
        #expect((attackerView["INR"]?["victim"] ?? 0) <= 0)
    }
}
