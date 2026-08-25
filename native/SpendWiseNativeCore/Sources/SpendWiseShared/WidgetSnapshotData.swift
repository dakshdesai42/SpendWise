import Foundation

public struct WidgetCategoryEntry: Codable, Sendable, Equatable {
    public var name: String
    public var amount: Decimal
    public var displayName: String?
    public var icon: String?
    public var colorHex: String?

    public init(
        name: String,
        amount: Decimal,
        displayName: String? = nil,
        icon: String? = nil,
        colorHex: String? = nil
    ) {
        self.name = name
        self.amount = amount
        self.displayName = displayName
        self.icon = icon
        self.colorHex = colorHex
    }
}

public struct WidgetQuickAdd: Codable, Sendable, Equatable {
    public var merchant: String
    public var amount: Decimal
    public var category: String

    public init(merchant: String, amount: Decimal, category: String) {
        self.merchant = merchant
        self.amount = amount
        self.category = category
    }
}

public struct WidgetBillEntry: Codable, Sendable, Equatable {
    public var ruleId: String
    public var name: String
    public var amount: Decimal
    public var currency: String
    public var dueDateEpoch: TimeInterval
    public var category: String

    public init(
        ruleId: String,
        name: String,
        amount: Decimal,
        currency: String,
        dueDateEpoch: TimeInterval,
        category: String
    ) {
        self.ruleId = ruleId
        self.name = name
        self.amount = amount
        self.currency = currency
        self.dueDateEpoch = dueDateEpoch
        self.category = category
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
    public var safeToSpendToday: Decimal?
    public var upcomingBills: [WidgetBillEntry]?
    public var spentToday: Decimal?
    public var momPercentChange: Double?
    public var weekBars: [Decimal]?
    public var quickAdds: [WidgetQuickAdd]?
    public var pendingQueuedCount: Int?
    /// Whether the Lock Screen accessories should hide their amounts while
    /// the device is locked. Mirrors the app's Face ID app-lock preference,
    /// which lives in `UserDefaults.standard` and so is invisible to the
    /// widget process — it has to travel in the snapshot.
    ///
    /// Optional, and read through `shouldRedactOnLockScreen`, so a snapshot
    /// written by an older build still decodes.
    public var redactOnLockScreen: Bool?

    /// Defaults to redacting. An absent value means a snapshot from a build
    /// that predates this flag, and for money on a Lock Screen the safe
    /// reading of "unknown" is to cover it up.
    public var shouldRedactOnLockScreen: Bool { redactOnLockScreen ?? true }

    public init(
        totalSpent: Decimal,
        totalIncome: Decimal,
        transactionCount: Int,
        budgetLimit: Decimal?,
        budgetSpent: Decimal?,
        currencyCode: String,
        topCategories: [WidgetCategoryEntry],
        lastUpdated: Date,
        safeToSpendToday: Decimal? = nil,
        upcomingBills: [WidgetBillEntry]? = nil,
        spentToday: Decimal? = nil,
        momPercentChange: Double? = nil,
        weekBars: [Decimal]? = nil,
        quickAdds: [WidgetQuickAdd]? = nil,
        pendingQueuedCount: Int? = nil,
        redactOnLockScreen: Bool? = nil
    ) {
        self.totalSpent = totalSpent
        self.totalIncome = totalIncome
        self.transactionCount = transactionCount
        self.budgetLimit = budgetLimit
        self.budgetSpent = budgetSpent
        self.currencyCode = currencyCode
        self.topCategories = topCategories
        self.lastUpdated = lastUpdated
        self.safeToSpendToday = safeToSpendToday
        self.upcomingBills = upcomingBills
        self.spentToday = spentToday
        self.momPercentChange = momPercentChange
        self.weekBars = weekBars
        self.quickAdds = quickAdds
        self.pendingQueuedCount = pendingQueuedCount
        self.redactOnLockScreen = redactOnLockScreen
    }

    public static let appGroupID = "group.com.spendwise42.app"
    public static let userDefaultsKey = "widget_snapshot"

    public static func load() -> WidgetSnapshotData? {
        guard let defaults = UserDefaults(suiteName: appGroupID),
              let data = defaults.data(forKey: userDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshotData.self, from: data)
    }
}
