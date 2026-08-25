import Foundation
import Testing
@testable import SpendWiseNativeCore

// THE BUG THESE LOCK IN.
//
// The persisted monthly aggregate is written by a data service with no
// session, which used to take the calculator's `homeCurrency = "USD"`
// default. Since an amount that cannot be converted into the home currency is
// deliberately EXCLUDED from the headline, a user whose money is in rupees
// had their whole month excluded from a dollar total and the document stored
// `totalSpent: 0`. Home's six-month trend chart reads exactly those
// documents, so it drew a flat zero line for every non-USD user.

@Suite("Home-currency aggregates")
struct HomeCurrencyAggregateTests {

    private func dec(_ s: String) -> Decimal { Decimal(string: s)! }

    private func expense(
        _ amount: Decimal,
        _ currency: String,
        type: EntryType = .expense,
        category: String = "food"
    ) -> Expense {
        Expense(
            id: UUID().uuidString, userId: "u1", note: "n",
            category: category, amount: amount, currency: currency,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            month: "2026-07", type: type
        )
    }

    // MARK: dominantCurrency — the honest answer for a caller with no session

    @Test("A single-currency month resolves to that currency")
    func singleCurrencyMonth() {
        let month = [expense(500, "INR"), expense(300, "INR")]
        #expect(ExpenseSummaryCalculator.dominantCurrency(of: month) == "INR")
    }

    @Test("A mixed month resolves to the largest bucket")
    func mixedMonthPicksLargest() {
        let month = [expense(5000, "INR"), expense(20, "USD")]
        #expect(ExpenseSummaryCalculator.dominantCurrency(of: month) == "INR")
    }

    @Test("Ties break on the code, so two devices agree")
    func tiesAreDeterministic() {
        let a = ExpenseSummaryCalculator.dominantCurrency(of: [expense(100, "USD"), expense(100, "EUR")])
        let b = ExpenseSummaryCalculator.dominantCurrency(of: [expense(100, "EUR"), expense(100, "USD")])
        #expect(a == b)
    }

    @Test("An income-only month still resolves")
    func incomeOnlyMonth() {
        #expect(ExpenseSummaryCalculator.dominantCurrency(of: [expense(900, "GBP", type: .income)]) == "GBP")
    }

    @Test("An empty month has no answer")
    func emptyMonth() {
        #expect(ExpenseSummaryCalculator.dominantCurrency(of: []) == nil)
    }

    // MARK: The regression itself

    @Test("A rupee month summarised for a rupee user is NOT zero")
    func rupeeMonthIsNotZeroed() {
        let month = [expense(500, "INR"), expense(300, "INR")]
        let currency = ExpenseSummaryCalculator.dominantCurrency(of: month)!
        let summary = ExpenseSummaryCalculator.summarize(month, homeCurrency: currency)

        #expect(summary.totalSpent == 800)
        #expect(summary.currency == "INR")
        #expect(!summary.hasUnconvertedSpending)
    }

    @Test("The old behaviour — summarising a rupee month as dollars — still zeroes it")
    func theOldBehaviourIsStillWrong() {
        // Not a regression guard so much as a statement of WHY the parameter
        // is now required: this is what every non-USD user was getting, and
        // the calculator is right to refuse to relabel rupees as dollars.
        let month = [expense(500, "INR"), expense(300, "INR")]
        let summary = ExpenseSummaryCalculator.summarize(month, homeCurrency: "USD")

        #expect(summary.totalSpent == .zero)
        #expect(summary.unconvertedTotalsByCurrency["INR"] == 800)
    }

    // MARK: reconciled(to:) — the reader closing the gap

    @Test("A summary already in the viewer's currency is returned untouched")
    func matchingCurrencyIsUntouched() {
        let month = [expense(500, "INR"), expense(300, "INR")]
        let summary = ExpenseSummaryCalculator.summarize(month, homeCurrency: "INR")
        #expect(summary.reconciled(to: "INR") == summary)
        // Case-insensitively, too — "inr" and "INR" are one currency.
        #expect(summary.reconciled(to: "inr") == summary)
    }

    @Test("A summary stored in another currency is rebuilt from the per-currency breakdown")
    func rebuildsFromBreakdown() {
        // What the aggregate writer produces for a rupee month.
        let month = [expense(500, "INR"), expense(300, "INR")]
        let stored = ExpenseSummaryCalculator.summarize(month, homeCurrency: "USD")
        #expect(stored.totalSpent == .zero)   // the bug, as stored

        // What the trend chart now does with it.
        let viewed = stored.reconciled(to: "INR")
        #expect(viewed.totalSpent == 800)
        #expect(viewed.currency == "INR")
        #expect(!viewed.hasUnconvertedSpending)
    }

    @Test("Reconciling a mixed month counts the home currency and reports the rest")
    func mixedMonthIsHonest() {
        let month = [expense(5000, "INR"), expense(20, "USD")]
        let stored = ExpenseSummaryCalculator.summarize(month, homeCurrency: "INR")

        let viewed = stored.reconciled(to: "USD")
        #expect(viewed.totalSpent == 20)
        #expect(viewed.currency == "USD")
        // The rupees are not invented into dollars, and not silently dropped.
        #expect(viewed.unconvertedTotalsByCurrency["INR"] == 5000)
        #expect(viewed.hasUnconvertedSpending)
    }

    @Test("Reconciling never invents a cross-rate")
    func neverInventsARate() {
        let month = [expense(5000, "INR")]
        let stored = ExpenseSummaryCalculator.summarize(month, homeCurrency: "INR")
        let viewed = stored.reconciled(to: "USD")
        // 5000 rupees is not 5000 dollars, and the document carries no rate.
        #expect(viewed.totalSpent == .zero)
        #expect(viewed.unconvertedTotalsByCurrency["INR"] == 5000)
    }

    @Test("Category totals are dropped rather than relabelled")
    func categoryTotalsAreNotRelabelled() {
        let month = [expense(5000, "INR", category: "food")]
        let stored = ExpenseSummaryCalculator.summarize(month, homeCurrency: "INR")
        #expect(!stored.categoryTotals.isEmpty)

        // Keeping them would present rupee per-category figures as dollars —
        // the exact mistake the multicurrency work exists to prevent.
        #expect(stored.reconciled(to: "USD").categoryTotals.isEmpty)
    }

    @Test("Income reconciles on the same rule as spending")
    func incomeReconciles() {
        let month = [expense(900, "GBP", type: .income), expense(100, "GBP")]
        let stored = ExpenseSummaryCalculator.summarize(month, homeCurrency: "USD")
        #expect(stored.totalIncome == .zero)

        let viewed = stored.reconciled(to: "GBP")
        #expect(viewed.totalIncome == 900)
        #expect(viewed.totalSpent == 100)
    }

    // MARK: A stale amountHome must never outrank the expense's own currency

    @Test("An expense already in the home currency uses its own amount, not a stale amountHome")
    func sameCurrencyBeatsStaleAmountHome() {
        // The state that produces this: the user logged a 950 USD expense
        // while their home currency was rupees, so `amountHome` holds 79,000
        // INR. They later switched home to USD in Settings. `amountHome` is
        // now a rupee figure, and returning it as dollars is an ~83x error.
        let expense = Expense(
            id: "e1", userId: "u1", note: "Rent",
            category: "rent", amount: 950,
            amountHome: 79_000,
            currency: "USD",
            date: Date(timeIntervalSince1970: 1_700_000_000),
            month: "2026-07", type: .expense
        )
        #expect(expense.resolvedHomeAmount(homeCurrency: "USD") == 950)
        #expect(expense.budgetAmountInHome(homeCurrency: "USD") == 950)

        let summary = ExpenseSummaryCalculator.summarize([expense], homeCurrency: "USD")
        #expect(summary.totalSpent == 950)
    }

    @Test("A foreign expense still uses its stored conversion")
    func foreignExpenseStillConverts() {
        let expense = Expense(
            id: "e1", userId: "u1", note: "Hotel",
            category: "travel", amount: 100,
            amountHome: 8_300,
            currency: "USD",
            date: Date(timeIntervalSince1970: 1_700_000_000),
            month: "2026-07", type: .expense
        )
        // Home is rupees and the expense is dollars, so the stored conversion
        // is the only answer available — and is used.
        #expect(expense.resolvedHomeAmount(homeCurrency: "INR") == 8_300)
    }

    @Test("An empty summary reconciles to zero, not a crash")
    func emptySummaryReconciles() {
        let viewed = MonthlySummary.empty.reconciled(to: "JPY")
        #expect(viewed.totalSpent == .zero)
        #expect(viewed.currency == "JPY")
    }
}
