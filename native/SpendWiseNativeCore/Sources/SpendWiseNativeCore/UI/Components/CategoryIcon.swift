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
    ///
    /// Lock-protected: written on MainActor, but read from any context that
    /// formats category labels (notification schedulers, widget snapshot
    /// writing). An unsynchronized Dictionary read during a write is
    /// undefined behavior that surfaces as *random* crashes — never trade
    /// this lock away for speed; lookups are O(1) anyway.
    public static var userCategories: [SpendCategory] {
        get {
            registryLock.lock()
            defer { registryLock.unlock() }
            return _userCategories
        }
        set {
            registryLock.lock()
            defer { registryLock.unlock() }
            _userCategories = newValue
            rebuildIndexLocked()
        }
    }

    nonisolated(unsafe) private static var _userCategories: [SpendCategory] = []
    /// O(1) lookup index over `userCategories` (by id and by normalized name).
    nonisolated(unsafe) private static var entityIndex: [String: SpendCategory] = [:]
    private static let registryLock = NSLock()

    /// Caller must hold `registryLock`.
    private static func rebuildIndexLocked() {
        var index: [String: SpendCategory] = [:]
        // Insert names first so IDs win collisions (IDs are exact identity).
        for category in _userCategories {
            let normalizedName = category.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if !normalizedName.isEmpty {
                index[normalizedName] = category
            }
        }
        for category in _userCategories {
            index[category.id] = category
        }
        entityIndex = index
    }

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
    /// Indexed: exact ID hit first, then normalized-name hit.
    private static func resolveEntity(for key: String) -> SpendCategory? {
        registryLock.lock()
        defer { registryLock.unlock() }
        if let byId = entityIndex[key] { return byId }
        let normalized = key.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return entityIndex[normalized]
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
        SpendWiseIconContainer(size: size, accent: info.color, style: .category) {
            Image(systemName: info.symbol)
                .font(SpendWiseFont.scaled(size: size * 0.4, weight: .bold))
                .foregroundStyle(info.color)
        }
    }
}

public struct SpendWiseIconContainer<Content: View>: View {
    public enum Style {
        case category
        case brandLogo
    }

    private let size: CGFloat
    private let accent: Color
    private let style: Style
    private let content: Content

    public init(
        size: CGFloat,
        accent: Color,
        style: Style = .category,
        @ViewBuilder content: () -> Content
    ) {
        self.size = size
        self.accent = accent
        self.style = style
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            shape
                .fill(baseFill)

            shape
                .fill(
                    LinearGradient(
                        colors: gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            shape
                .strokeBorder(SpendWiseColors.iconHairline, lineWidth: 0.6)

            shape
                .strokeBorder(accent.opacity(0.22), lineWidth: 1)
                .blendMode(.screen)

            content
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        // SCROLL PERF: cast the shadow from the shape's PATH (an opaque tile
        // behind), not from the clipped ZStack's alpha — this icon renders in
        // every expense row and category chip, so a per-frame alpha shadow was
        // a real list cost. Identical look, near-free.
        .background(shape.fill(baseFill).shadow(
            color: accent.opacity(style == .brandLogo ? 0.10 : 0.16),
            radius: max(2, size * 0.12), y: max(1, size * 0.05)
        ))
    }

    private var cornerRadius: CGFloat {
        min(SpendWiseRadius.md, size * 0.32)
    }

    private var baseFill: Color {
        switch style {
        case .category:
            return SpendWiseColors.surfaceHover
        case .brandLogo:
            return Color.white.opacity(0.96)
        }
    }

    private var gradientColors: [Color] {
        switch style {
        case .category:
            return [
                accent.opacity(0.24),
                accent.opacity(0.10),
                Color.white.opacity(0.03)
            ]
        case .brandLogo:
            return [
                accent.opacity(0.10),
                Color.white.opacity(0.08),
                Color.black.opacity(0.04)
            ]
        }
    }
}
#endif
