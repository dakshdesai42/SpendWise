import Foundation

public enum AvoidableSpendCalculator {
    /// Aggregates avoidable expenses into a summary with weekly breakdown and trend.
    public static func calculate(
        currentExpenses: [Expense],
        previousExpenses: [Expense],
        calendar: Calendar = .current
    ) -> AvoidableSpendSummary? {
        let currentOnlyExpenses = currentExpenses.filter { $0.type == .expense }
        let avoidable = currentOnlyExpenses.filter { $0.isAvoidable }

        // Return nil if no avoidable expenses exist at all
        guard !avoidable.isEmpty else { return nil }

        let totalAvoidable = avoidable.reduce(Decimal.zero) { $0 + $1.amount }
        let totalSpending = currentOnlyExpenses.reduce(Decimal.zero) { $0 + $1.amount }

        // Previous month avoidable
        let previousAvoidable = previousExpenses.filter { $0.type == .expense && $0.isAvoidable }
        let previousTotal: Decimal? = previousAvoidable.isEmpty ? nil : previousAvoidable.reduce(Decimal.zero) { $0 + $1.amount }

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
            categoryTotals[expense.category, default: .zero] += expense.amount
        }
        let topCategories = categoryTotals
            .map { (category: $0.key, amount: $0.value) }
            .sorted { $0.amount > $1.amount }
            .prefix(3)
            .map { $0 }

        // Weekly breakdown
        let weeklyBreakdown = buildWeeklyBreakdown(expenses: avoidable, calendar: calendar)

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
            let daysSinceStart = calendar.dateComponents([.day], from: startOfFirstWeek, to: expense.date).day ?? 0
            let weekIndex = max(0, daysSinceStart / 7)
            weeks[weekIndex, default: .zero] += expense.amount

            if weekStarts[weekIndex] == nil {
                weekStarts[weekIndex] = calendar.date(byAdding: .day, value: weekIndex * 7, to: startOfFirstWeek)
            }
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"

        let totalWeeks = max(1, (calendar.dateComponents([.day], from: startOfFirstWeek, to: latest).day ?? 0) / 7 + 1)

        return (0..<totalWeeks).map { weekIndex in
            let weekStart = weekStarts[weekIndex] ?? calendar.date(byAdding: .day, value: weekIndex * 7, to: startOfFirstWeek)!
            return AvoidableSpendSummary.WeeklyAvoidable(
                weekNumber: weekIndex + 1,
                label: "Wk \(weekIndex + 1)",
                amount: weeks[weekIndex] ?? .zero
            )
        }
    }
}
