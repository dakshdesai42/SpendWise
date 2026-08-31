import Foundation

// MARK: - BudgetSpendingCalculator
//
// Budget progress: how much of each category's allowance has been used.
//
// Budgets are set in ONE currency — the user's — so this applies the same
// rule as `ExpenseSummaryCalculator`: never add two currencies together. See
// that file for the full reasoning. The short version: summing a ₹5,000 lunch
// into a dollar budget used to make the budget look blown when it was not.
//
// Every month is resolved into `homeCurrency`, including a foreign-only month.
// Anything unconvertible is reported separately rather than counted at face
// value or silently dropped.

public struct BudgetSpendingSummary: Equatable, Sendable {
    public let totalSpent: Decimal
    public let categoryTotals: [String: Decimal]

    /// What `totalSpent` and `categoryTotals` are denominated in.
    public let currency: String

    /// Raw spending per currency with no conversion applied — always exact.
    public let totalsByCurrency: [String: Decimal]

    /// Foreign spending that could not be converted, and is therefore NOT in
    /// `totalSpent`. Non-empty means budget progress is understated and the
    /// UI should say so rather than imply the budget is intact.
    public let unconvertedTotalsByCurrency: [String: Decimal]

    public var hasUnconvertedSpending: Bool { !unconvertedTotalsByCurrency.isEmpty }

    public init(
        totalSpent: Decimal,
        categoryTotals: [String: Decimal],
        currency: String = "USD",
        totalsByCurrency: [String: Decimal] = [:],
        unconvertedTotalsByCurrency: [String: Decimal] = [:]
    ) {
        self.totalSpent = totalSpent
        self.categoryTotals = categoryTotals
        self.currency = currency
        self.totalsByCurrency = totalsByCurrency
        self.unconvertedTotalsByCurrency = unconvertedTotalsByCurrency
    }
}

public enum BudgetSpendingCalculator {
    /// Budget math tracks the transaction amount saved on each expense entry.
    /// Keys spending by `CategoryResolver.key(for:)` — the categoryId for
    /// system categories (e.g. `system_food`), the lowercased name for
    /// legacy/custom ones. Budget rows are saved with the same canonical keys
    /// so renames don't break totals.
    /// `homeCurrency` is REQUIRED — see `ExpenseSummaryCalculator.summarize`
    /// for why a default here silently zeroed non-USD users' totals.
    public static func summarize(
        _ expenses: [Expense],
        homeCurrency: String
    ) -> BudgetSpendingSummary {
        var categoryTotals: [String: Decimal] = [:]
        var totalsByCurrency: [String: Decimal] = [:]
        var spending: [Expense] = []

        for expense in expenses where expense.type == .expense {
            // `budgetAmount` = your share when the expense was split with
            // friends — a ₹2,000 dinner you fronted only costs your budget
            // your ₹500 share.
            totalsByCurrency[
                ExpenseSummaryCalculator.normalized(expense.currency), default: .zero
            ] += expense.budgetAmount
            spending.append(expense)
        }

        let resolved = ExpenseSummaryCalculator.resolveTotals(
            spending: spending,
            totalsByCurrency: totalsByCurrency,
            homeCurrency: homeCurrency
        )

        for expense in spending {
            guard let value = resolved.contribution(expense) else { continue }
            categoryTotals[CategoryResolver.key(for: expense), default: .zero] += value
        }

        return BudgetSpendingSummary(
            totalSpent: resolved.total,
            categoryTotals: categoryTotals,
            currency: resolved.currency,
            totalsByCurrency: totalsByCurrency,
            unconvertedTotalsByCurrency: resolved.unconverted
        )
    }
}
