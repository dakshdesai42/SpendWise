import Foundation

/// Result of an intelligent spending prediction for the remainder of a month.
public struct SpendingPrediction: Equatable, Sendable {
    /// Predicted total spend by month end.
    public let projectedMonthEndSpend: Decimal
    /// How much of the remaining spend is from known upcoming recurring bills.
    public let upcomingRecurringTotal: Decimal
    /// Confidence level of the prediction (0.0–1.0).
    public let confidence: Double
    /// Human-readable explanation of why we predicted this amount.
    public let explanation: String

    public init(
        projectedMonthEndSpend: Decimal,
        upcomingRecurringTotal: Decimal,
        confidence: Double,
        explanation: String
    ) {
        self.projectedMonthEndSpend = projectedMonthEndSpend
        self.upcomingRecurringTotal = upcomingRecurringTotal
        self.confidence = confidence
        self.explanation = explanation
    }
}

/// Multi-signal prediction engine that replaces simple linear extrapolation
/// with four weighted signals for more accurate budget forecasting.
///
/// **Signals:**
/// 1. Day-of-week pattern: Spending varies by weekday (e.g. weekends are higher).
/// 2. Recurring awareness: Known upcoming bills are added deterministically.
/// 3. Payday cycle detection: uses the user's actual payday from the shared
///    financial profile when set, falling back to common paydays (1st, 15th).
/// 4. Historical month blending: Blends current pace with prior months' patterns.
public enum SpendingPredictionEngine {

    // MARK: - Public API

    /// Predict month-end spending using multiple signals.
    ///
    /// - Parameters:
    ///   - currentMonthExpenses: Expenses already recorded this month.
    ///   - historicalExpenses: Expenses from prior months (ideally 2–3 months).
    ///   - upcomingRecurringAmount: Sum of known recurring bills still due this month.
    ///   - month: The month key (YYYY-MM) being predicted.
    ///   - referenceDate: The "today" date for the prediction.
    ///   - calendar: Calendar for date math.
    public static func predict(
        currentMonthExpenses: [Expense],
        historicalExpenses: [Expense],
        upcomingRecurringAmount: Decimal,
        month: String,
        referenceDate: Date = Date(),
        calendar: Calendar = .current,
        paydayDay: Int? = nil
    ) -> SpendingPrediction? {
        guard let monthStart = MonthKeyNavigator.date(from: month, calendar: calendar),
              let dayRange = calendar.range(of: .day, in: .month, for: monthStart),
              let monthEnd = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: monthStart)
        else { return nil }

        let totalDays = dayRange.count
        let normalizedRef = calendar.startOfDay(for: referenceDate)
        let clampedRef = min(max(normalizedRef, monthStart), monthEnd)
        let elapsed = max(1, (calendar.dateComponents([.day], from: monthStart, to: clampedRef).day ?? 0) + 1)
        let remainingDays = max(0, totalDays - elapsed)

        let currentSpent = currentMonthExpenses
            .filter { $0.type == .expense }
            .reduce(Decimal.zero) { $0 + $1.amount }

        // If month is over, no prediction needed
        guard remainingDays > 0 else {
            return SpendingPrediction(
                projectedMonthEndSpend: currentSpent,
                upcomingRecurringTotal: 0,
                confidence: 1.0,
                explanation: "Month is complete."
            )
        }

        // MARK: Signal 1 — Day-of-week weighted projection
        let dowProjection = dayOfWeekProjection(
            expenses: currentMonthExpenses,
            monthStart: monthStart,
            elapsed: elapsed,
            totalDays: totalDays,
            calendar: calendar
        )

        // MARK: Signal 2 — Recurring awareness (deterministic)
        let discretionaryProjection = dowProjection - currentSpent
        let discretionaryRemaining = max(0, discretionaryProjection)

        // MARK: Signal 3 — Payday cycle adjustment
        let paydayMultiplier = paydayCycleMultiplier(
            elapsed: elapsed,
            totalDays: totalDays,
            calendar: calendar,
            monthStart: monthStart,
            paydayDay: paydayDay
        )

        // MARK: Signal 4 — Historical month blending
        let historicalAvg = historicalMonthlyAverage(
            historicalExpenses: historicalExpenses,
            calendar: calendar
        )

        // Weighted combination
        let signals = combineSignals(
            currentSpent: currentSpent,
            discretionaryRemaining: discretionaryRemaining,
            paydayMultiplier: paydayMultiplier,
            upcomingRecurring: upcomingRecurringAmount,
            historicalAvg: historicalAvg,
            elapsed: elapsed,
            totalDays: totalDays
        )

        let confidence = computeConfidence(
            elapsed: elapsed,
            totalDays: totalDays,
            hasHistorical: historicalAvg != nil
        )

        return SpendingPrediction(
            projectedMonthEndSpend: signals.projected,
            upcomingRecurringTotal: upcomingRecurringAmount,
            confidence: confidence,
            explanation: signals.explanation
        )
    }

    // MARK: - Signal 1: Day-of-week weighting

    /// Groups current month spending by weekday, then projects remaining days
    /// using per-weekday averages instead of a flat daily average.
    private static func dayOfWeekProjection(
        expenses: [Expense],
        monthStart: Date,
        elapsed: Int,
        totalDays: Int,
        calendar: Calendar
    ) -> Decimal {
        // Count spend per weekday (1=Sun, 7=Sat)
        var weekdaySpend: [Int: Decimal] = [:]
        var weekdayDayCount: [Int: Int] = [:]

        for dayOffset in 0..<elapsed {
            guard let date = calendar.date(byAdding: .day, value: dayOffset, to: monthStart) else { continue }
            let wd = calendar.component(.weekday, from: date)
            weekdayDayCount[wd, default: 0] += 1
        }

        for expense in expenses where expense.type == .expense {
            let wd = calendar.component(.weekday, from: expense.date)
            weekdaySpend[wd, default: .zero] += expense.amount
        }

        // Per-weekday average
        var weekdayAvg: [Int: Decimal] = [:]
        let overallDailyAvg = expenses.filter { $0.type == .expense }
            .reduce(Decimal.zero) { $0 + $1.amount } / Decimal(max(1, elapsed))

        for wd in 1...7 {
            if let count = weekdayDayCount[wd], count > 0, let spend = weekdaySpend[wd] {
                weekdayAvg[wd] = spend / Decimal(count)
            } else {
                weekdayAvg[wd] = overallDailyAvg
            }
        }

        // Project remaining days using weekday pattern
        let currentSpent = expenses.filter { $0.type == .expense }.reduce(Decimal.zero) { $0 + $1.amount }
        var projected = currentSpent

        for dayOffset in elapsed..<totalDays {
            guard let date = calendar.date(byAdding: .day, value: dayOffset, to: monthStart) else { continue }
            let wd = calendar.component(.weekday, from: date)
            projected += weekdayAvg[wd] ?? overallDailyAvg
        }

        return projected
    }

    // MARK: - Signal 3: Payday cycle detection

    /// Adjusts projection if we're currently in a pre-payday lull or post-payday spike.
    /// ONE FINANCIAL BRAIN: when the user has told us their payday (shared
    /// cashflow profile), that single date drives the cycle — the 1st/15th
    /// guess only applies when nothing better is known.
    private static func paydayCycleMultiplier(
        elapsed: Int,
        totalDays: Int,
        calendar: Calendar,
        monthStart: Date,
        paydayDay: Int?
    ) -> Decimal {
        // The user's actual payday (clamped to this month's length), or the
        // common-payday guess when they haven't set one.
        let payDays: [Int]
        if let paydayDay {
            payDays = [min(max(1, paydayDay), totalDays)]
        } else {
            payDays = [1, 15]
        }
        var futurePaydays = 0

        for dayOffset in elapsed..<totalDays {
            guard let date = calendar.date(byAdding: .day, value: dayOffset, to: monthStart) else { continue }
            let dayNum = calendar.component(.day, from: date)
            if payDays.contains(dayNum) { futurePaydays += 1 }
        }

        // Small upward adjustment if payday(s) are still coming
        if futurePaydays > 0 {
            return Decimal(string: "1.05")! // 5% bump per remaining payday
        }
        return Decimal(1)
    }

    // MARK: - Signal 4: Historical month blending

    /// Compute average monthly spend from historical data.
    private static func historicalMonthlyAverage(
        historicalExpenses: [Expense],
        calendar: Calendar
    ) -> Decimal? {
        let expenseOnly = historicalExpenses.filter { $0.type == .expense }
        guard !expenseOnly.isEmpty else { return nil }

        // Group by month
        var monthTotals: [String: Decimal] = [:]
        for expense in expenseOnly {
            let key = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date, calendar: calendar)
            monthTotals[key, default: .zero] += expense.amount
        }

        guard !monthTotals.isEmpty else { return nil }
        let total = monthTotals.values.reduce(Decimal.zero, +)
        return total / Decimal(monthTotals.count)
    }

    // MARK: - Signal combination

    private struct CombinedResult {
        let projected: Decimal
        let explanation: String
    }

    private static func combineSignals(
        currentSpent: Decimal,
        discretionaryRemaining: Decimal,
        paydayMultiplier: Decimal,
        upcomingRecurring: Decimal,
        historicalAvg: Decimal?,
        elapsed: Int,
        totalDays: Int
    ) -> CombinedResult {
        // Base: day-of-week pattern + recurring bills
        let adjustedDiscretionary = discretionaryRemaining * paydayMultiplier
        var baseProjection = currentSpent + adjustedDiscretionary + upcomingRecurring

        var explanationParts: [String] = []

        // Blend with historical if available
        if let historical = historicalAvg, elapsed < totalDays / 2 {
            // Early in month: lean more on history. Weight shifts to current data as month progresses.
            let elapsedRatio = Decimal(elapsed) / Decimal(totalDays)
            let historyWeight = max(Decimal(string: "0.15")!, Decimal(string: "0.4")! - elapsedRatio)
            let currentWeight = Decimal(1) - historyWeight
            baseProjection = baseProjection * currentWeight + historical * historyWeight
            explanationParts.append("blended with \(Int(truncating: NSDecimalNumber(decimal: historyWeight * 100)))% historical data")
        }

        if upcomingRecurring > 0 {
            explanationParts.append("includes known recurring bills")
        }

        if paydayMultiplier > 1 {
            explanationParts.append("adjusted for upcoming payday")
        }

        explanationParts.insert("day-of-week spending patterns", at: 0)

        let explanation = "Based on " + explanationParts.joined(separator: ", ") + "."

        return CombinedResult(projected: baseProjection, explanation: explanation)
    }

    // MARK: - Confidence

    private static func computeConfidence(
        elapsed: Int,
        totalDays: Int,
        hasHistorical: Bool
    ) -> Double {
        // Base confidence scales with how much of the month has passed
        var confidence = Double(elapsed) / Double(totalDays)

        // Historical data improves confidence early in the month
        if hasHistorical {
            confidence = min(1.0, confidence + 0.15)
        }

        // Minimum 20% confidence
        return max(0.2, min(1.0, confidence))
    }
}
