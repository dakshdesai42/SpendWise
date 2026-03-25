import Foundation

public struct AvoidableSpendSummary: Equatable, Sendable {
    public let totalAvoidable: Decimal
    public let totalSpending: Decimal
    public let avoidableCount: Int
    public let totalExpenseCount: Int
    public let previousMonthAvoidable: Decimal?
    public let trend: Trend
    public let topAvoidableCategories: [(category: String, amount: Decimal)]
    public let weeklyBreakdown: [WeeklyAvoidable]

    public enum Trend: String, Equatable, Sendable {
        case up, down, flat, new
    }

    public struct WeeklyAvoidable: Identifiable, Equatable, Sendable {
        public var id: Int { weekNumber }
        public let weekNumber: Int
        public let label: String
        public let amount: Decimal

        public init(weekNumber: Int, label: String, amount: Decimal) {
            self.weekNumber = weekNumber
            self.label = label
            self.amount = amount
        }
    }

    public init(
        totalAvoidable: Decimal,
        totalSpending: Decimal,
        avoidableCount: Int,
        totalExpenseCount: Int,
        previousMonthAvoidable: Decimal?,
        trend: Trend,
        topAvoidableCategories: [(category: String, amount: Decimal)],
        weeklyBreakdown: [WeeklyAvoidable]
    ) {
        self.totalAvoidable = totalAvoidable
        self.totalSpending = totalSpending
        self.avoidableCount = avoidableCount
        self.totalExpenseCount = totalExpenseCount
        self.previousMonthAvoidable = previousMonthAvoidable
        self.trend = trend
        self.topAvoidableCategories = topAvoidableCategories
        self.weeklyBreakdown = weeklyBreakdown
    }

    public var avoidablePercentage: Double {
        guard totalSpending > 0 else { return 0 }
        return NSDecimalNumber(decimal: totalAvoidable).doubleValue / NSDecimalNumber(decimal: totalSpending).doubleValue * 100
    }

    public var percentChange: Double? {
        guard let prev = previousMonthAvoidable, prev > 0 else { return nil }
        let delta = totalAvoidable - prev
        return NSDecimalNumber(decimal: delta).doubleValue / NSDecimalNumber(decimal: prev).doubleValue * 100
    }

    public static func == (lhs: AvoidableSpendSummary, rhs: AvoidableSpendSummary) -> Bool {
        lhs.totalAvoidable == rhs.totalAvoidable &&
        lhs.totalSpending == rhs.totalSpending &&
        lhs.avoidableCount == rhs.avoidableCount &&
        lhs.totalExpenseCount == rhs.totalExpenseCount &&
        lhs.previousMonthAvoidable == rhs.previousMonthAvoidable &&
        lhs.trend == rhs.trend &&
        lhs.weeklyBreakdown == rhs.weeklyBreakdown &&
        lhs.topAvoidableCategories.count == rhs.topAvoidableCategories.count
    }
}
