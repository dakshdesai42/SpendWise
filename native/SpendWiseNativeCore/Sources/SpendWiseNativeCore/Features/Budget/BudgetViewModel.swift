import Foundation
import Observation

public struct BudgetCategoryRow: Identifiable, Equatable {
    public let id: UUID
    public var name: String
    public var amount: String

    public init(id: UUID = UUID(), name: String = "", amount: String = "") {
        self.id = id
        self.name = name
        self.amount = amount
    }
}

@MainActor
@Observable
public final class BudgetViewModel {
    public private(set) var month: String
    public private(set) var budget: BudgetData?
    public private(set) var spentByCategory: [String: Decimal] = [:]
    public private(set) var totalSpent: Decimal = 0
    public private(set) var insights: BudgetInsights?

    public private(set) var isLoading = false
    public private(set) var isSaving = false
    public private(set) var errorMessage: String?

    public var isEditing = false
    public var editOverall: String = "0.00"
    public var editCategories: [BudgetCategoryRow] = []

    public var hasUnsavedChanges: Bool {
        guard isEditing else { return false }
        guard let budget else { return !editCategories.isEmpty }
        let currentCategories = budget.categories
        if editCategories.count != currentCategories.count { return true }
        for row in editCategories {
            // Keys are already canonical (system_food, custom name, etc.)
            let key = row.name
            guard let existing = currentCategories[key],
                  let rowAmount = Decimal(string: row.amount),
                  rowAmount == existing else { return true }
        }
        return false
    }

    private let budgetService: BudgetDataService
    private let expensesService: ExpensesService?
    private let calendar: Calendar
    private let referenceDateProvider: () -> Date

    public static let defaultCategoryKeys = [
        "food", "transport", "rent", "entertainment",
        "education", "shopping", "health", "subscription", "utilities", "other"
    ]

    public private(set) var availableCategories: [String] = BudgetViewModel.defaultCategoryKeys

    /// Category entities set by the host — used to resolve canonical keys and display names.
    public private(set) var categoryEntities: [SpendCategory] = []

    /// Cached display name lookup (key → name). Rebuilt in setCategories().
    private var displayNameCache: [String: String] = [:]

    public init(
        month: String = MonthKeyFormatter.monthKey(for: Date()),
        budgetService: BudgetDataService,
        expensesService: ExpensesService? = nil,
        calendar: Calendar = .current,
        referenceDateProvider: @escaping () -> Date = Date.init
    ) {
        self.month = month
        self.budgetService = budgetService
        self.expensesService = expensesService
        self.calendar = calendar
        self.referenceDateProvider = referenceDateProvider
    }

    /// Update available categories from the user's custom category list.
    /// Uses canonical keys (system ID for system categories, lowercased name for custom)
    /// so budget rows align with spending aggregation from `CategoryResolver`.
    public func setCategories(_ categories: [SpendCategory]) {
        categoryEntities = categories
        let keys = categories.map { canonicalKey(for: $0) }
        availableCategories = keys.isEmpty ? BudgetViewModel.defaultCategoryKeys : keys
        // Rebuild O(1) display-name lookup
        var cache: [String: String] = [:]
        for cat in categories {
            cache[cat.id] = cat.name.capitalized
            let nameKey = cat.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if cache[nameKey] == nil { cache[nameKey] = cat.name.capitalized }
        }
        displayNameCache = cache
    }

    /// Returns the canonical key for a category entity: system ID for system categories,
    /// lowercased name for custom ones. Matches `CategoryResolver.key(for:)` output.
    private func canonicalKey(for cat: SpendCategory) -> String {
        if cat.id.hasPrefix("system_") {
            return cat.id
        }
        return cat.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Resolves a budget key to a display name. Checks category entities first (by ID,
    /// then by name), falls back to `CategoryIcon.info(for:)` for static lookup.
    public func displayName(for key: String) -> String {
        // O(1) cached lookup
        if let cached = displayNameCache[key] { return cached }
        let normalized = key.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = displayNameCache[normalized] { return cached }
        #if canImport(SwiftUI)
        return CategoryIcon.info(for: key).label
        #else
        return key.capitalized
        #endif
    }

    public func load(userId: String) async {
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil

        do {
            let loaded = try await budgetService.loadBudget(userId: userId, month: month)
            // Migrate legacy name-keyed budget rows to canonical keys so they
            // align with `CategoryResolver.key(for:)` used by the spending calculator.
            if var data = loaded {
                data = migrateBudgetKeys(data)
                budget = data
            } else {
                budget = loaded
            }

            if let expensesService {
                let expenses = try await expensesService.expenses(userId: userId, month: month)
                let summary = BudgetSpendingCalculator.summarize(expenses)
                spentByCategory = summary.categoryTotals
                totalSpent = summary.totalSpent
            }
            recalculateInsights()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Translates legacy name-keyed budget rows (e.g. "food") to canonical keys
    /// (e.g. "system_food") when the user has category entities loaded.
    private func migrateBudgetKeys(_ data: BudgetData) -> BudgetData {
        guard !categoryEntities.isEmpty else { return data }
        var migrated: [String: Decimal] = [:]
        for (key, value) in data.categories {
            let normalized = key.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            // Check if this is already a canonical key (system ID or matching entity name)
            if categoryEntities.contains(where: { $0.id == key }) {
                migrated[key] = value
            } else if let cat = categoryEntities.first(where: {
                $0.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalized
            }) {
                migrated[canonicalKey(for: cat)] = value
            } else {
                migrated[key] = value
            }
        }
        return BudgetData(overall: data.overall, categories: migrated, currency: data.currency)
    }

    public func startEditing() {
        isEditing = true
        if let budget, !budget.categories.isEmpty {
            editCategories = budget.categories.map { key, value in
                BudgetCategoryRow(name: key, amount: "\(value)")
            }.sorted { $0.name < $1.name }
        } else {
            editCategories = []
        }
        recalculateOverall()
    }

    public func cancelEditing() {
        isEditing = false
        editCategories = []
        editOverall = "0.00"
        errorMessage = nil
    }

    public func addCategory() {
        let usedNames = Set(editCategories.map { $0.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) })
        let nextAvailable = availableCategories.first { !usedNames.contains($0) } ?? ""
        editCategories.append(BudgetCategoryRow(name: nextAvailable, amount: ""))
    }

    public func removeCategory(id: UUID) {
        editCategories.removeAll { $0.id == id }
        recalculateOverall()
    }

    public func setCategoryAmount(id: UUID, amount: String) {
        guard let index = editCategories.firstIndex(where: { $0.id == id }) else { return }
        editCategories[index].amount = amount
        recalculateOverall()
    }

    public func setCategoryName(id: UUID, name: String) {
        guard let index = editCategories.firstIndex(where: { $0.id == id }) else { return }
        editCategories[index].name = name
    }

    public func save(userId: String) async -> Bool {
        guard !isSaving else { return false }

        var categories: [String: Decimal] = [:]
        for row in editCategories {
            // row.name is already a canonical key (system_food, custom name, etc.)
            let key = row.name
            guard !key.isEmpty else { continue }
            guard let amount = Decimal(string: row.amount), amount >= 0 else {
                errorMessage = "Enter valid amounts for all categories."
                return false
            }
            categories[key] = amount
        }

        if categories.isEmpty {
            errorMessage = "Add at least one category."
            return false
        }

        isSaving = true
        defer { isSaving = false }
        errorMessage = nil

        let currency = budget?.currency ?? "USD"
        let newBudget = BudgetData(
            overall: categories.values.reduce(Decimal.zero, +),
            categories: categories,
            currency: currency
        )

        do {
            try await budgetService.saveBudget(userId: userId, month: month, budget: newBudget)
            budget = newBudget
            isEditing = false
            editCategories = []
            recalculateOverall()
            recalculateInsights()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func deleteBudget(userId: String) async -> Bool {
        guard !isSaving else { return false }

        isSaving = true
        defer { isSaving = false }
        errorMessage = nil

        do {
            try await budgetService.deleteBudget(userId: userId, month: month)
            budget = nil
            isEditing = false
            editCategories = []
            editOverall = "0.00"
            spentByCategory = [:]
            totalSpent = 0
            insights = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func moveToPreviousMonth() {
        if let previous = MonthKeyNavigator.previousMonth(from: month, calendar: calendar) {
            month = previous
        }
    }

    public func moveToNextMonth() {
        if let next = MonthKeyNavigator.nextMonth(from: month, calendar: calendar) {
            month = next
        }
    }

    public var budgetProgress: Double {
        guard let budget, budget.overall > 0 else { return 0 }
        return NSDecimalNumber(decimal: totalSpent).doubleValue /
               NSDecimalNumber(decimal: budget.overall).doubleValue
    }

    public var remaining: Decimal {
        guard let budget else { return 0 }
        return budget.overall - totalSpent
    }

    public var projectedMonthEndSpend: Decimal? {
        insights?.projectedMonthEndSpend
    }

    public var safeToSpendToday: Decimal? {
        insights?.safeToSpendToday
    }

    public var projectedOverage: Decimal? {
        insights?.projectedOverage
    }

    private static let decimalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private func recalculateOverall() {
        let sum = editCategories.compactMap { Decimal(string: $0.amount) }.reduce(Decimal.zero, +)
        editOverall = Self.decimalFormatter.string(from: NSDecimalNumber(decimal: sum)) ?? "0.00"
    }

    private func recalculateInsights() {
        insights = BudgetInsightsCalculator.calculate(
            month: month,
            budget: budget?.overall,
            spent: totalSpent,
            referenceDate: referenceDateProvider(),
            calendar: calendar
        )
    }
}
