import Foundation

/// Pure calculator that aggregates expenses into day-level heatmap data.
/// Uses percentile-based intensity tiers so the color scale adapts to the
/// user's actual spending range rather than using fixed dollar thresholds.
public enum SpendingHeatmapCalculator {

    /// Build heatmap data for a given month from its expenses.
    /// - Parameters:
    ///   - expenses: All expenses for the month (both expense and income types included; only `.expense` counted).
    ///   - month: Month key in "YYYY-MM" format.
    ///   - calendar: Calendar for date calculations.
    /// - Returns: Aggregated `MonthHeatmapData`, or `nil` if the month key is invalid.
    public static func calculate(
        expenses: [Expense],
        month: String,
        homeCurrency: String = "USD",
        calendar: Calendar = .current
    ) -> MonthHeatmapData? {
        guard let monthStart = MonthKeyNavigator.date(from: month, calendar: calendar),
              let dayRange = calendar.range(of: .day, in: .month, for: monthStart) else {
            return nil
        }

        // Group expenses by day key
        var grouped: [String: [Expense]] = [:]
        var unconvertedTotalsByCurrency: [String: Decimal] = [:]
        for expense in expenses where expense.type == .expense {
            let key = DayKeyFormatter.dayKey(for: expense.date, calendar: calendar)
            grouped[key, default: []].append(expense)
            if ExpenseSummaryCalculator.spendingContribution(expense, homeCurrency: homeCurrency) == nil {
                unconvertedTotalsByCurrency[
                    ExpenseSummaryCalculator.normalized(expense.currency), default: .zero
                ] += expense.budgetAmount
            }
        }

        // Calculate per-day totals first (needed for percentile thresholds)
        var dayTotals: [String: Decimal] = [:]
        for (key, dayExpenses) in grouped {
            dayTotals[key] = dayExpenses
                .compactMap { ExpenseSummaryCalculator.spendingContribution($0, homeCurrency: homeCurrency) }
                .reduce(Decimal.zero, +)
        }

        // Compute percentile thresholds from non-zero day totals
        let nonZeroTotals = dayTotals.values.filter { $0 > 0 }.sorted()
        let thresholds = percentileThresholds(from: nonZeroTotals)

        // Build DaySpending for every day in the month
        var days: [String: DaySpending] = [:]
        var monthTotal: Decimal = .zero
        var peakDay: DaySpending?
        var activeDayCount = 0

        for dayOffset in 0..<dayRange.count {
            guard let date = calendar.date(byAdding: .day, value: dayOffset, to: monthStart) else { continue }
            let dayKey = DayKeyFormatter.dayKey(for: date, calendar: calendar)
            let dayExpenses = grouped[dayKey] ?? []
            let total = dayTotals[dayKey] ?? .zero

            // Category breakdown
            var byCategory: [String: Decimal] = [:]
            var dayUnconverted: [String: Decimal] = [:]
            for expense in dayExpenses {
                guard let amount = ExpenseSummaryCalculator.spendingContribution(
                    expense,
                    homeCurrency: homeCurrency
                ) else {
                    dayUnconverted[
                        ExpenseSummaryCalculator.normalized(expense.currency), default: .zero
                    ] += expense.budgetAmount
                    continue
                }
                let key = CategoryResolver.key(for: expense)
                byCategory[key, default: .zero] += amount
            }

            let intensity = classify(total: total, thresholds: thresholds)

            let spending = DaySpending(
                dayKey: dayKey,
                date: date,
                total: total,
                byCategory: byCategory,
                expenses: dayExpenses,
                intensity: intensity,
                unconvertedTotalsByCurrency: dayUnconverted
            )

            days[dayKey] = spending
            monthTotal += total
            if !dayExpenses.isEmpty { activeDayCount += 1 }
            if peakDay == nil || total > (peakDay?.total ?? 0) {
                peakDay = spending
            }
        }

        let dailyAverage: Decimal = activeDayCount > 0
            ? monthTotal / Decimal(activeDayCount)
            : .zero

        return MonthHeatmapData(
            month: month,
            days: days,
            monthTotal: monthTotal,
            dailyAverage: dailyAverage,
            peakDay: peakDay,
            activeDayCount: activeDayCount,
            currencyCode: ExpenseSummaryCalculator.normalized(homeCurrency),
            unconvertedTotalsByCurrency: unconvertedTotalsByCurrency
        )
    }

    // MARK: - Percentile-based intensity

    /// Returns (p25, p50, p75) thresholds from sorted non-zero totals.
    private static func percentileThresholds(from sorted: [Decimal]) -> (Decimal, Decimal, Decimal) {
        guard !sorted.isEmpty else { return (0, 0, 0) }
        let count = sorted.count
        let p25 = sorted[max(0, count / 4 - 1)]
        let p50 = sorted[max(0, count / 2 - 1)]
        let p75 = sorted[max(0, count * 3 / 4 - 1)]
        return (p25, p50, p75)
    }

    private static func classify(total: Decimal, thresholds: (Decimal, Decimal, Decimal)) -> SpendingIntensity {
        guard total > 0 else { return .none }
        let (p25, p50, p75) = thresholds
        // If all thresholds are 0 (single day), treat any spend as moderate
        if p75 == 0 { return .moderate }
        if total <= p25 { return .low }
        if total <= p50 { return .moderate }
        if total <= p75 { return .high }
        return .veryHigh
    }
}
