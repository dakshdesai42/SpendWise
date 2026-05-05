import Foundation

public struct BudgetInsights: Equatable, Sendable {
    public let month: String
    public let budget: Decimal
    public let spent: Decimal
    public let remaining: Decimal
    public let progress: Double
    public let projectedMonthEndSpend: Decimal
    public let projectedOverage: Decimal
    public let safeToSpendToday: Decimal
    public let averageDailySpend: Decimal
    public let daysElapsed: Int
    public let daysRemainingInclusive: Int
    public let totalDaysInMonth: Int
    public let prediction: SpendingPrediction?

    public var isProjectedToOverspend: Bool {
        projectedOverage > .zero
    }

    /// Best-available projection: uses intelligent prediction if available, else linear.
    public var bestProjectedSpend: Decimal {
        prediction?.projectedMonthEndSpend ?? projectedMonthEndSpend
    }

    /// Best-available overage: uses intelligent prediction if available, else linear.
    public var bestProjectedOverage: Decimal {
        max(.zero, bestProjectedSpend - budget)
    }

    public init(
        month: String,
        budget: Decimal,
        spent: Decimal,
        remaining: Decimal,
        progress: Double,
        projectedMonthEndSpend: Decimal,
        projectedOverage: Decimal,
        safeToSpendToday: Decimal,
        averageDailySpend: Decimal,
        daysElapsed: Int,
        daysRemainingInclusive: Int,
        totalDaysInMonth: Int,
        prediction: SpendingPrediction? = nil
    ) {
        self.month = month
        self.budget = budget
        self.spent = spent
        self.remaining = remaining
        self.progress = progress
        self.projectedMonthEndSpend = projectedMonthEndSpend
        self.projectedOverage = projectedOverage
        self.safeToSpendToday = safeToSpendToday
        self.averageDailySpend = averageDailySpend
        self.daysElapsed = daysElapsed
        self.daysRemainingInclusive = daysRemainingInclusive
        self.totalDaysInMonth = totalDaysInMonth
        self.prediction = prediction
    }
}

public enum BudgetInsightsCalculator {
    public static func calculate(
        month: String,
        budget: Decimal?,
        spent: Decimal,
        referenceDate: Date = Date(),
        calendar: Calendar = .current,
        prediction: SpendingPrediction? = nil
    ) -> BudgetInsights? {
        guard let budget, budget > .zero else { return nil }
        guard let monthStart = MonthKeyNavigator.date(from: month, calendar: calendar),
              let dayRange = calendar.range(of: .day, in: .month, for: monthStart),
              let monthEnd = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: monthStart)
        else {
            return nil
        }

        let normalizedReference = calendar.startOfDay(for: referenceDate)
        let clampedReference = min(max(normalizedReference, monthStart), monthEnd)
        let totalDays = dayRange.count
        let elapsed = max(1, calendar.dateComponents([.day], from: monthStart, to: clampedReference).day.map { $0 + 1 } ?? 1)
        let remainingDays = max(1, calendar.dateComponents([.day], from: clampedReference, to: monthEnd).day.map { $0 + 1 } ?? 1)
        let remaining = budget - spent
        let progress = NSDecimalNumber(decimal: spent).doubleValue / NSDecimalNumber(decimal: budget).doubleValue
        let averageDailySpend = spent / Decimal(elapsed)
        let projectedMonthEndSpend = averageDailySpend * Decimal(totalDays)
        let projectedOverage = max(.zero, projectedMonthEndSpend - budget)
        let safeToSpendToday = remaining / Decimal(remainingDays)

        return BudgetInsights(
            month: month,
            budget: budget,
            spent: spent,
            remaining: remaining,
            progress: progress,
            projectedMonthEndSpend: projectedMonthEndSpend,
            projectedOverage: projectedOverage,
            safeToSpendToday: safeToSpendToday,
            averageDailySpend: averageDailySpend,
            daysElapsed: elapsed,
            daysRemainingInclusive: remainingDays,
            totalDaysInMonth: totalDays
        )
    }
}
