#if canImport(SwiftUI)
import SwiftUI

public enum CategoryIcon {
    public struct Info {
        public let symbol: String
        public let color: Color
        public let label: String
    }

    // MARK: - User Category Registry

    /// Shared category entities set by the host so all display layers can resolve
    /// canonical keys to custom icons/colors without threading entities everywhere.
    /// Written on MainActor during app startup and category edits; read from views.
    nonisolated(unsafe) public static var userCategories: [SpendCategory] = []

    /// Returns display info from a `SpendCategory` entity (user-customized icon/color).
    public static func info(for category: SpendCategory) -> Info {
        Info(
            symbol: category.icon,
            color: Color(hex: category.colorHex),
            label: category.name.capitalized
        )
    }

    /// Returns display info by category name string or system category ID.
    /// Checks user category entities first (for custom icon/color), then falls
    /// through to the static built-in mapping.
    public static func info(for category: String) -> Info {
        // Check user category entities first — by ID, then by name
        if let entity = resolveEntity(for: category) {
            return info(for: entity)
        }
        return builtinInfo(for: category)
    }

    /// Resolves a canonical key or name to a user category entity.
    private static func resolveEntity(for key: String) -> SpendCategory? {
        // Match by ID (e.g. "system_food" or custom UUID)
        if let cat = userCategories.first(where: { $0.id == key }) {
            return cat
        }
        // Match by normalized name
        let normalized = key.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return userCategories.first(where: {
            $0.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalized
        })
    }

    /// Returns the hex color string for a category key if a user entity exists.
    /// Returns nil for built-in categories (whose colors are defined in code, not hex).
    public static func colorHex(for key: String) -> String? {
        resolveEntity(for: key)?.colorHex
    }

    /// Display label for a canonical key — usable from non-SwiftUI contexts too.
    /// Checks user entities first, then falls through to built-in mapping.
    public static func displayLabel(for key: String) -> String {
        if let entity = resolveEntity(for: key) {
            return entity.name.capitalized
        }
        return builtinInfo(for: key).label
    }

    /// Static built-in mapping (no entity lookup). Used as the fallback.
    public static func builtinInfo(for category: String) -> Info {
        let key = category.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        switch key {
        // Expense categories — legacy names and system IDs
        case "food", "dining", "restaurant", "groceries", "system_food":
            return Info(symbol: "fork.knife", color: SpendWiseColors.categorySky, label: "Food")
        case "transport", "transportation", "travel", "uber", "lyft", "system_transport":
            return Info(symbol: "car.fill", color: SpendWiseColors.categoryTeal, label: "Transport")
        case "rent", "housing", "mortgage", "system_rent":
            return Info(symbol: "house.fill", color: SpendWiseColors.categoryGreen, label: "Rent")
        case "entertainment", "fun", "movies", "games", "system_entertainment":
            return Info(symbol: "film.fill", color: SpendWiseColors.categoryAmber, label: "Entertainment")
        case "education", "school", "books", "courses", "system_education":
            return Info(symbol: "book.fill", color: SpendWiseColors.categoryCyan, label: "Education")
        case "shopping", "clothes", "clothing", "retail", "system_shopping":
            return Info(symbol: "bag.fill", color: SpendWiseColors.categoryRose, label: "Shopping")
        case "health", "medical", "pharmacy", "gym", "fitness", "system_health":
            return Info(symbol: "heart.fill", color: SpendWiseColors.categoryCoral, label: "Health")
        case "subscription", "subscriptions", "system_subscription":
            return Info(symbol: "repeat", color: SpendWiseColors.categorySunflower, label: "Subscription")
        case "utilities", "bills", "system_utilities":
            return Info(symbol: "bolt.fill", color: SpendWiseColors.categoryLime, label: "Utilities")
        case "system_other_expense":
            return Info(symbol: "ellipsis.circle.fill", color: SpendWiseColors.categoryGray, label: "Other")
        // Income categories — legacy names and system IDs
        case "salary", "income", "paycheck", "wages", "system_salary":
            return Info(symbol: "banknote.fill", color: SpendWiseColors.categoryGreen, label: "Salary")
        case "freelance", "contract", "side hustle", "system_freelance":
            return Info(symbol: "laptopcomputer", color: SpendWiseColors.categoryTeal, label: "Freelance")
        case "investment", "investments", "dividends", "stocks", "system_investment":
            return Info(symbol: "chart.line.uptrend.xyaxis", color: SpendWiseColors.categorySky, label: "Investment")
        case "gift", "gifts", "bonus", "system_gift":
            return Info(symbol: "gift.fill", color: SpendWiseColors.categoryRose, label: "Gift")
        case "refund", "reimbursement", "cashback", "system_refund":
            return Info(symbol: "arrow.uturn.backward.circle.fill", color: SpendWiseColors.categoryAmber, label: "Refund")
        case "rental", "rental income", "property", "system_rental":
            return Info(symbol: "building.2.fill", color: SpendWiseColors.categoryCyan, label: "Rental")
        case "system_other_income":
            return Info(symbol: "ellipsis.circle.fill", color: SpendWiseColors.categoryGray, label: "Other")
        default:
            return Info(symbol: "ellipsis.circle.fill", color: SpendWiseColors.categoryGray, label: category.capitalized)
        }
    }
}

public struct CategoryIconView: View {
    private let category: String
    private let size: CGFloat

    public init(category: String, size: CGFloat = 36) {
        self.category = category
        self.size = size
    }

    public var body: some View {
        let info = CategoryIcon.info(for: category)
        ZStack {
            Circle()
                .fill(info.color.opacity(0.15))
            Image(systemName: info.symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(info.color)
        }
        .frame(width: size, height: size)
    }
}
#endif
