import Foundation

public struct WidgetCategoryEntry: Codable, Sendable, Equatable {
    public var name: String
    public var amount: Decimal
    /// Pre-resolved display name (e.g. "Food" instead of "system_food").
    public var displayName: String?
    /// SF Symbol name for this category.
    public var icon: String?
    /// Hex color string for this category (e.g. "#0A84FF").
    public var colorHex: String?

    public init(name: String, amount: Decimal, displayName: String? = nil, icon: String? = nil, colorHex: String? = nil) {
        self.name = name
        self.amount = amount
        self.displayName = displayName
        self.icon = icon
        self.colorHex = colorHex
    }
}

public struct WidgetSnapshotData: Codable, Sendable, Equatable {
    public var totalSpent: Decimal
    public var totalIncome: Decimal
    public var transactionCount: Int
    public var budgetLimit: Decimal?
    public var budgetSpent: Decimal?
    public var currencyCode: String
    public var topCategories: [WidgetCategoryEntry]
    public var lastUpdated: Date

    public init(
        totalSpent: Decimal,
        totalIncome: Decimal,
        transactionCount: Int,
        budgetLimit: Decimal?,
        budgetSpent: Decimal?,
        currencyCode: String,
        topCategories: [WidgetCategoryEntry],
        lastUpdated: Date
    ) {
        self.totalSpent = totalSpent
        self.totalIncome = totalIncome
        self.transactionCount = transactionCount
        self.budgetLimit = budgetLimit
        self.budgetSpent = budgetSpent
        self.currencyCode = currencyCode
        self.topCategories = topCategories
        self.lastUpdated = lastUpdated
    }

    public static let appGroupID = "group.com.spendwise42.app"
    public static let userDefaultsKey = "widget_snapshot"

    public static func load() -> WidgetSnapshotData? {
        guard let defaults = UserDefaults(suiteName: appGroupID),
              let data = defaults.data(forKey: userDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshotData.self, from: data)
    }
}
