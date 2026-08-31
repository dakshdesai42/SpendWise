import Foundation
import Testing
@testable import SpendWiseNativeCore

/// The personal↔Split bridge: a split-linked expense costs your budget your
/// SHARE, not the full fronted amount.
struct SplitLinkedBudgetTests {
    private func expense(
        amount: Decimal,
        share: Decimal? = nil,
        type: EntryType = .expense,
        category: String = "food"
    ) -> Expense {
        Expense(
            id: UUID().uuidString, userId: "u", note: "dinner",
            category: category, amount: amount, currency: "INR",
            date: Date(), type: type,
            splitShareAmount: share,
            splitExpenseId: share == nil ? nil : "se1"
        )
    }

    @Test
    func budgetAmountDefaultsToFullAmount() {
        #expect(expense(amount: 2000).budgetAmount == 2000)
        #expect(!expense(amount: 2000).isSplitLinked)
    }

    @Test
    func budgetAmountUsesShareWhenLinked() {
        let linked = expense(amount: 2000, share: 500)
        #expect(linked.budgetAmount == 500)
        #expect(linked.isSplitLinked)
    }

    @Test
    func shareNeverExceedsRecordedAmount() {
        #expect(expense(amount: 2000, share: 9999).budgetAmount == 2000)
        #expect(expense(amount: 2000, share: -5).budgetAmount == 2000)
    }

    @Test
    func zeroShareMeansFullyCovered() {
        // You were covered entirely — the dinner cost you nothing.
        #expect(expense(amount: 2000, share: 0).budgetAmount == 0)
    }

    @Test
    func budgetCalculatorCountsShares() {
        let summary = BudgetSpendingCalculator.summarize([
            expense(amount: 2000, share: 500),
            expense(amount: 300),
        ], homeCurrency: "INR")
        #expect(summary.totalSpent == 800)
    }

    @Test
    func expenseSummaryCountsShares() {
        let summary = ExpenseSummaryCalculator.summarize([
            expense(amount: 2000, share: 500),
            expense(amount: 300),
            expense(amount: 1000, type: .income),
        ], homeCurrency: "INR")
        #expect(summary.totalSpent == 800)
        #expect(summary.totalIncome == 1000)
        #expect(summary.transactionCount == 2)
    }

    @Test
    func decodingOldRecordsLeavesLinkNil() throws {
        // Offline-queue JSON written before the bridge existed must decode.
        let old = expense(amount: 100)
        var json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(old)
        ) as! [String: Any]
        json.removeValue(forKey: "splitShareAmount")
        json.removeValue(forKey: "splitExpenseId")
        let data = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(Expense.self, from: data)
        #expect(decoded.splitShareAmount == nil)
        #expect(decoded.budgetAmount == 100)
    }
}
