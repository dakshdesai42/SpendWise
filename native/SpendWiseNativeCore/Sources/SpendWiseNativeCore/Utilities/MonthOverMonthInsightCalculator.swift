import Foundation

public enum MonthOverMonthInsightCalculator {
    /// Compare category-level spending between two months and return the top N biggest changes.
    public static func calculate(
        currentExpenses: [Expense],
        previousExpenses: [Expense],
        homeCurrency: String = "USD",
        limit: Int = 3
    ) -> [MonthOverMonthInsight] {
        let currentTotals = categoryTotals(for: currentExpenses, homeCurrency: homeCurrency)
        let previousTotals = categoryTotals(for: previousExpenses, homeCurrency: homeCurrency)

        let allCategories = Set(currentTotals.keys).union(previousTotals.keys)

        var insights: [MonthOverMonthInsight] = []
        for category in allCategories {
            let current = currentTotals[category] ?? .zero
            let previous = previousTotals[category] ?? .zero
            let delta = current - previous

            guard delta != .zero else { continue }

            let absDelta = delta >= .zero ? delta : -delta
            let direction: MonthOverMonthInsight.Direction = delta > .zero ? .up : .down

            let percentChange: Double?
            if previous > .zero {
                let prevD = NSDecimalNumber(decimal: previous).doubleValue
                let deltaD = NSDecimalNumber(decimal: delta).doubleValue
                percentChange = (deltaD / prevD) * 100
            } else {
                percentChange = nil // new category, no previous baseline
            }

            insights.append(MonthOverMonthInsight(
                category: category,
                previousAmount: previous,
                currentAmount: current,
                absoluteDelta: absDelta,
                percentChange: percentChange,
                direction: direction
            ))
        }

        return insights
            .sorted { $0.absoluteDelta > $1.absoluteDelta }
            .prefix(limit)
            .map { $0 }
    }

    private static func categoryTotals(
        for expenses: [Expense],
        homeCurrency: String
    ) -> [String: Decimal] {
        var totals: [String: Decimal] = [:]
        for expense in expenses where expense.type == .expense {
            guard let amount = ExpenseSummaryCalculator.spendingContribution(
                expense,
                homeCurrency: homeCurrency
            ) else { continue }
            let key = CategoryResolver.key(for: expense)
            totals[key, default: .zero] += amount
        }
        return totals
    }
}
