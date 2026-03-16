import Foundation

public struct MonthlySummary: Equatable, Codable {
    public var categoryTotals: [String: Decimal]
    public var totalSpent: Decimal
    public var totalSpentHome: Decimal
    public var totalIncome: Decimal
    public var transactionCount: Int

    public init(
        categoryTotals: [String: Decimal],
        totalSpent: Decimal,
        totalSpentHome: Decimal,
        totalIncome: Decimal = .zero,
        transactionCount: Int
    ) {
        self.categoryTotals = categoryTotals
        self.totalSpent = totalSpent
        self.totalSpentHome = totalSpentHome
        self.totalIncome = totalIncome
        self.transactionCount = transactionCount
    }

    public static let empty = MonthlySummary(
        categoryTotals: [:],
        totalSpent: .zero,
        totalSpentHome: .zero,
        totalIncome: .zero,
        transactionCount: 0
    )
}
