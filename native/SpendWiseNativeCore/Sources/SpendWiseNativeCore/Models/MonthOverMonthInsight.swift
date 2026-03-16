import Foundation

public struct MonthOverMonthInsight: Identifiable, Equatable, Sendable {
    public var id: String { category }
    public let category: String
    public let previousAmount: Decimal
    public let currentAmount: Decimal
    public let absoluteDelta: Decimal
    public let percentChange: Double?
    public let direction: Direction

    public enum Direction: String, Equatable, Sendable {
        case up, down, flat
    }

    public init(
        category: String,
        previousAmount: Decimal,
        currentAmount: Decimal,
        absoluteDelta: Decimal,
        percentChange: Double?,
        direction: Direction
    ) {
        self.category = category
        self.previousAmount = previousAmount
        self.currentAmount = currentAmount
        self.absoluteDelta = absoluteDelta
        self.percentChange = percentChange
        self.direction = direction
    }
}
