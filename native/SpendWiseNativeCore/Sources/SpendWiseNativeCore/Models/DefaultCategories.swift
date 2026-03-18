import Foundation

public enum DefaultCategories {
    // Category palette aligned with the app's core accent system:
    // blue:       #0A84FF
    // cyan:       #64D2FF
    // green:      #32D74B
    // orange:     #FF9F0A
    // pink:       #FF375F
    // red:        #FF453A
    // yellow:     #FFD60A
    // gray:       #8E8E93

    /// System expense categories matching the current hardcoded lists.
    public static func expense(userId: String) -> [SpendCategory] {
        [
            SpendCategory(id: "system_food", userId: userId, name: "food", type: .expense,
                     icon: "fork.knife", colorHex: "#0A84FF", sortOrder: 0, isSystem: true),
            SpendCategory(id: "system_transport", userId: userId, name: "transport", type: .expense,
                     icon: "car.fill", colorHex: "#64D2FF", sortOrder: 1, isSystem: true),
            SpendCategory(id: "system_rent", userId: userId, name: "rent", type: .expense,
                     icon: "house.fill", colorHex: "#32D74B", sortOrder: 2, isSystem: true),
            SpendCategory(id: "system_entertainment", userId: userId, name: "entertainment", type: .expense,
                     icon: "film.fill", colorHex: "#FF9F0A", sortOrder: 3, isSystem: true),
            SpendCategory(id: "system_education", userId: userId, name: "education", type: .expense,
                     icon: "book.fill", colorHex: "#64D2FF", sortOrder: 4, isSystem: true),
            SpendCategory(id: "system_shopping", userId: userId, name: "shopping", type: .expense,
                     icon: "bag.fill", colorHex: "#FF375F", sortOrder: 5, isSystem: true),
            SpendCategory(id: "system_health", userId: userId, name: "health", type: .expense,
                     icon: "heart.fill", colorHex: "#FF453A", sortOrder: 6, isSystem: true),
            SpendCategory(id: "system_subscription", userId: userId, name: "subscription", type: .expense,
                     icon: "repeat", colorHex: "#FFD60A", sortOrder: 7, isSystem: true),
            SpendCategory(id: "system_utilities", userId: userId, name: "utilities", type: .expense,
                     icon: "bolt.fill", colorHex: "#32D74B", sortOrder: 8, isSystem: true),
            SpendCategory(id: "system_other_expense", userId: userId, name: "other", type: .expense,
                     icon: "ellipsis.circle.fill", colorHex: "#8E8E93", sortOrder: 9, isSystem: true),
        ]
    }

    /// System income categories matching the current hardcoded lists.
    public static func income(userId: String) -> [SpendCategory] {
        [
            SpendCategory(id: "system_salary", userId: userId, name: "salary", type: .income,
                     icon: "banknote.fill", colorHex: "#32D74B", sortOrder: 0, isSystem: true),
            SpendCategory(id: "system_freelance", userId: userId, name: "freelance", type: .income,
                     icon: "laptopcomputer", colorHex: "#0A84FF", sortOrder: 1, isSystem: true),
            SpendCategory(id: "system_investment", userId: userId, name: "investment", type: .income,
                     icon: "chart.line.uptrend.xyaxis", colorHex: "#64D2FF", sortOrder: 2, isSystem: true),
            SpendCategory(id: "system_gift", userId: userId, name: "gift", type: .income,
                     icon: "gift.fill", colorHex: "#FF375F", sortOrder: 3, isSystem: true),
            SpendCategory(id: "system_refund", userId: userId, name: "refund", type: .income,
                     icon: "arrow.uturn.backward.circle.fill", colorHex: "#FF9F0A", sortOrder: 4, isSystem: true),
            SpendCategory(id: "system_rental", userId: userId, name: "rental", type: .income,
                     icon: "building.2.fill", colorHex: "#64D2FF", sortOrder: 5, isSystem: true),
            SpendCategory(id: "system_other_income", userId: userId, name: "other", type: .income,
                     icon: "ellipsis.circle.fill", colorHex: "#8E8E93", sortOrder: 6, isSystem: true),
        ]
    }

    /// All default categories (expense + income) for seeding.
    public static func all(userId: String) -> [SpendCategory] {
        expense(userId: userId) + income(userId: userId)
    }

    /// Lookup table mapping legacy category name → system category ID.
    /// Handles aliases (e.g. "dining" → "system_food").
    public static let legacyNameToSystemId: [String: String] = {
        var map: [String: String] = [:]
        // Expense aliases
        for name in ["food", "dining", "restaurant", "groceries"] { map[name] = "system_food" }
        for name in ["transport", "transportation", "travel", "uber", "lyft"] { map[name] = "system_transport" }
        for name in ["rent", "housing", "mortgage"] { map[name] = "system_rent" }
        for name in ["entertainment", "fun", "movies", "games"] { map[name] = "system_entertainment" }
        for name in ["education", "school", "books", "courses"] { map[name] = "system_education" }
        for name in ["shopping", "clothes", "clothing", "retail"] { map[name] = "system_shopping" }
        for name in ["health", "medical", "pharmacy", "gym", "fitness"] { map[name] = "system_health" }
        for name in ["subscription", "subscriptions"] { map[name] = "system_subscription" }
        for name in ["utilities", "bills"] { map[name] = "system_utilities" }
        // Income aliases
        for name in ["salary", "income", "paycheck", "wages"] { map[name] = "system_salary" }
        for name in ["freelance", "contract", "side hustle"] { map[name] = "system_freelance" }
        for name in ["investment", "investments", "dividends", "stocks"] { map[name] = "system_investment" }
        for name in ["gift", "gifts", "bonus"] { map[name] = "system_gift" }
        for name in ["refund", "reimbursement", "cashback"] { map[name] = "system_refund" }
        for name in ["rental", "rental income", "property"] { map[name] = "system_rental" }
        map["other"] = "system_other_expense" // default fallback for "other"
        return map
    }()
}
