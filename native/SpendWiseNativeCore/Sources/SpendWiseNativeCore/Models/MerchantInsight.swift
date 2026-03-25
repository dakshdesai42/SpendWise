import Foundation

public struct MerchantInsight: Identifiable, Equatable, Sendable {
    public var id: String { merchant }
    public let merchant: String
    public let totalSpent: Decimal
    public let transactionCount: Int
    public let averageAmount: Decimal
    public let trend: Trend
    public let previousMonthSpent: Decimal?
    public let topCategory: String

    public enum Trend: String, Equatable, Sendable {
        case up, down, flat, new
    }

    public init(
        merchant: String,
        totalSpent: Decimal,
        transactionCount: Int,
        averageAmount: Decimal,
        trend: Trend,
        previousMonthSpent: Decimal?,
        topCategory: String
    ) {
        self.merchant = merchant
        self.totalSpent = totalSpent
        self.transactionCount = transactionCount
        self.averageAmount = averageAmount
        self.trend = trend
        self.previousMonthSpent = previousMonthSpent
        self.topCategory = topCategory
    }

    public var percentChange: Double? {
        guard let prev = previousMonthSpent, prev > 0 else { return nil }
        let delta = totalSpent - prev
        return NSDecimalNumber(decimal: delta).doubleValue / NSDecimalNumber(decimal: prev).doubleValue * 100
    }
}
