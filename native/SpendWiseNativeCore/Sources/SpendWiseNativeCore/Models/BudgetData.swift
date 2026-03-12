import Foundation

public struct BudgetData: Equatable, Sendable {
    public var overall: Decimal
    public var categories: [String: Decimal]
    public var currency: String

    public init(
        overall: Decimal = 0,
        categories: [String: Decimal] = [:],
        currency: String = "USD"
    ) {
        self.overall = overall
        self.categories = categories
        self.currency = currency
    }

    /// Returns a copy where overall equals the sum of all category values.
    public func withOverallFromCategories() -> BudgetData {
        let sum = categories.values.reduce(Decimal.zero, +)
        return BudgetData(overall: sum, categories: categories, currency: currency)
    }
}
