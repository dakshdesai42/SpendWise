import Foundation

public enum ExpenseSummaryCalculator {
    public static func summarize(_ expenses: [Expense], homeCurrency: String = "USD") -> MonthlySummary {
        var categoryTotals: [String: Decimal] = [:]
        var totalSpent: Decimal = .zero
        var totalSpentHome: Decimal = .zero
        var totalIncome: Decimal = .zero
        var count = 0

        for expense in expenses {
            if expense.type == .income {
                totalIncome += expense.amount
            } else {
                // Split-linked expenses count YOUR share, not the full
                // fronted amount — the personal↔Split bridge.
                let amt = expense.budgetAmount
                totalSpent += amt
                totalSpentHome += amt
                count += 1
                categoryTotals[CategoryResolver.key(for: expense), default: .zero] += amt
            }
        }

        return MonthlySummary(
            categoryTotals: categoryTotals,
            totalSpent: totalSpent,
            totalSpentHome: totalSpentHome,
            totalIncome: totalIncome,
            transactionCount: count
        )
    }
}
