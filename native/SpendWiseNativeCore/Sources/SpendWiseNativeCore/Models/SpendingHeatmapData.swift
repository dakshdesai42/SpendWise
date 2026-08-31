import Foundation

/// Represents spending intensity for a single day in the heatmap calendar.
public struct DaySpending: Equatable, Sendable {
    public let dayKey: String
    public let date: Date
    public let total: Decimal
    public let byCategory: [String: Decimal]
    public let expenses: [Expense]
    public let intensity: SpendingIntensity
    public let unconvertedTotalsByCurrency: [String: Decimal]

    public init(
        dayKey: String,
        date: Date,
        total: Decimal,
        byCategory: [String: Decimal],
        expenses: [Expense],
        intensity: SpendingIntensity,
        unconvertedTotalsByCurrency: [String: Decimal] = [:]
    ) {
        self.dayKey = dayKey
        self.date = date
        self.total = total
        self.byCategory = byCategory
        self.expenses = expenses
        self.intensity = intensity
        self.unconvertedTotalsByCurrency = unconvertedTotalsByCurrency
    }
}

/// Five-tier intensity scale for heatmap color mapping.
public enum SpendingIntensity: Int, Equatable, Sendable, Comparable {
    case none = 0
    case low = 1
    case moderate = 2
    case high = 3
    case veryHigh = 4

    public static func < (lhs: SpendingIntensity, rhs: SpendingIntensity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Aggregated heatmap data for a full month.
public struct MonthHeatmapData: Equatable, Sendable {
    public let month: String
    public let days: [String: DaySpending]
    public let monthTotal: Decimal
    public let dailyAverage: Decimal
    public let peakDay: DaySpending?
    public let activeDayCount: Int
    public let currencyCode: String
    public let unconvertedTotalsByCurrency: [String: Decimal]

    public init(
        month: String,
        days: [String: DaySpending],
        monthTotal: Decimal,
        dailyAverage: Decimal,
        peakDay: DaySpending?,
        activeDayCount: Int,
        currencyCode: String = "USD",
        unconvertedTotalsByCurrency: [String: Decimal] = [:]
    ) {
        self.month = month
        self.days = days
        self.monthTotal = monthTotal
        self.dailyAverage = dailyAverage
        self.peakDay = peakDay
        self.activeDayCount = activeDayCount
        self.currencyCode = currencyCode
        self.unconvertedTotalsByCurrency = unconvertedTotalsByCurrency
    }
}
