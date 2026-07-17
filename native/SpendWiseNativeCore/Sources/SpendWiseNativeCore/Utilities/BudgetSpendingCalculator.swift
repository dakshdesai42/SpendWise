import Foundation

public struct BudgetSpendingSummary: Equatable, Sendable {
    public let totalSpent: Decimal
    public let categoryTotals: [String: Decimal]

    public init(totalSpent: Decimal, categoryTotals: [String: Decimal]) {
        self.totalSpent = totalSpent
        self.categoryTotals = categoryTotals
    }
}

public enum BudgetSpendingCalculator {
    /// Budget math should track the transaction amount saved on each expense entry.
    /// This mirrors the Budget screen logic so all budget progress surfaces match.
    /// Keys spending by `CategoryResolver.key(for:)` — returns the categoryId for
    /// system categories (e.g. `system_food`) and lowercased name for legacy/custom.
    /// Budget rows are saved with the same canonical keys so renames don't break totals.
    public static func summarize(_ expenses: [Expense]) -> BudgetSpendingSummary {
        var categoryTotals: [String: Decimal] = [:]
        var totalSpent: Decimal = .zero

        for expense in expenses where expense.type == .expense {
            let key = CategoryResolver.key(for: expense)
            // `budgetAmount` = your share when the expense was split with
            // friends — a ₹2,000 dinner you fronted only costs your budget
            // your ₹500 share.
            categoryTotals[key, default: .zero] += expense.budgetAmount
            totalSpent += expense.budgetAmount
        }

        return BudgetSpendingSummary(totalSpent: totalSpent, categoryTotals: categoryTotals)
    }
}
