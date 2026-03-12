import Foundation

public enum ExpenseSummaryCalculator {
    public static func summarize(_ expenses: [Expense]) -> MonthlySummary {
        var categoryTotals: [String: Decimal] = [:]
        var totalSpent: Decimal = .zero
        var totalSpentHome: Decimal = .zero
        var count = 0

        for expense in expenses where expense.type == .expense {
            totalSpent += expense.amount
            totalSpentHome += expense.amountHome ?? .zero
            count += 1
            categoryTotals[expense.category, default: .zero] += expense.amount
        }

        return MonthlySummary(
            categoryTotals: categoryTotals,
            totalSpent: totalSpent,
            totalSpentHome: totalSpentHome,
            transactionCount: count
        )
    }
}
