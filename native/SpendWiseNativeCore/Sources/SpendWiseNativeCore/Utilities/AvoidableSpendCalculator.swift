import Foundation

public enum AvoidableSpendCalculator {
    /// Aggregates avoidable expenses into a summary with weekly breakdown and trend.
    public static func calculate(
        currentExpenses: [Expense],
        previousExpenses: [Expense],
        homeCurrency: String = "USD",
        calendar: Calendar = .current
    ) -> AvoidableSpendSummary? {
        let currentOnlyExpenses = currentExpenses.filter { $0.type == .expense }
        let avoidable = currentOnlyExpenses.filter { $0.isAvoidable }

        // Return nil if no avoidable expenses exist at all
        guard !avoidable.isEmpty else { return nil }

        let totalAvoidable = safeTotal(avoidable, homeCurrency: homeCurrency)
        let totalSpending = safeTotal(currentOnlyExpenses, homeCurrency: homeCurrency)

        // Previous month avoidable
        let previousAvoidable = previousExpenses.filter { $0.type == .expense && $0.isAvoidable }
        let previousTotal: Decimal? = previousAvoidable.isEmpty
            ? nil
            : safeTotal(previousAvoidable, homeCurrency: homeCurrency)

        let trend: AvoidableSpendSummary.Trend
        if let prev = previousTotal, prev > 0 {
            let delta = totalAvoidable - prev
            let threshold = prev * Decimal(string: "0.05")!
            if delta > threshold {
                trend = .up
            } else if delta < -threshold {
                trend = .down
            } else {
                trend = .flat
            }
        } else {
            trend = .new
        }

        // Top avoidable categories
        var categoryTotals: [String: Decimal] = [:]
        for expense in avoidable {
            guard let amount = ExpenseSummaryCalculator.spendingContribution(
                expense,
                homeCurrency: homeCurrency
            ) else { continue }
            categoryTotals[expense.category, default: .zero] += amount
        }
        let topCategories = categoryTotals
            .map { (category: $0.key, amount: $0.value) }
            .sorted { $0.amount > $1.amount }
            .prefix(3)
            .map { $0 }

        // Weekly breakdown
        let weeklyBreakdown = buildWeeklyBreakdown(
            expenses: avoidable,
            homeCurrency: homeCurrency,
            calendar: calendar
        )

        return AvoidableSpendSummary(
            totalAvoidable: totalAvoidable,
            totalSpending: totalSpending,
            avoidableCount: avoidable.count,
            totalExpenseCount: currentOnlyExpenses.count,
            previousMonthAvoidable: previousTotal,
            trend: trend,
            topAvoidableCategories: topCategories,
            weeklyBreakdown: weeklyBreakdown
        )
    }

    private static func buildWeeklyBreakdown(
        expenses: [Expense],
        homeCurrency: String,
        calendar: Calendar
    ) -> [AvoidableSpendSummary.WeeklyAvoidable] {
        guard let earliest = expenses.map(\.date).min(),
              let latest = expenses.map(\.date).max() else {
            return []
        }

        // Find the Monday of the week containing the earliest date
        let startOfFirstWeek = calendar.dateInterval(of: .weekOfMonth, for: earliest)?.start ?? earliest

        var weeks: [Int: Decimal] = [:]
        var weekStarts: [Int: Date] = [:]

        for expense in expenses {
            guard let amount = ExpenseSummaryCalculator.spendingContribution(
                expense,
                homeCurrency: homeCurrency
            ) else { continue }
            let daysSinceStart = calendar.dateComponents([.day], from: startOfFirstWeek, to: expense.date).day ?? 0
            let weekIndex = max(0, daysSinceStart / 7)
            weeks[weekIndex, default: .zero] += amount

            if weekStarts[weekIndex] == nil {
                weekStarts[weekIndex] = calendar.date(byAdding: .day, value: weekIndex * 7, to: startOfFirstWeek)
            }
        }

        let totalWeeks = max(1, (calendar.dateComponents([.day], from: startOfFirstWeek, to: latest).day ?? 0) / 7 + 1)

        return (0..<totalWeeks).map { weekIndex in
            return AvoidableSpendSummary.WeeklyAvoidable(
                weekNumber: weekIndex + 1,
                label: "Wk \(weekIndex + 1)",
                amount: weeks[weekIndex] ?? .zero
            )
        }
    }

    private static func safeTotal(_ expenses: [Expense], homeCurrency: String) -> Decimal {
        expenses
            .compactMap { ExpenseSummaryCalculator.spendingContribution($0, homeCurrency: homeCurrency) }
            .reduce(Decimal.zero, +)
    }
}
