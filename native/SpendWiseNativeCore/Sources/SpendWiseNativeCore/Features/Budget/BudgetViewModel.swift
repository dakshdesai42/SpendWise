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

    /// The user's home currency, set by the host from their profile. A budget
    /// is denominated in exactly one currency, and this is it.
    ///
    /// Every expense is resolved into this currency, including a month that
    /// contains only foreign spending. See `BudgetSpendingCalculator`.
    public var homeCurrency: String = "USD" {
        didSet {
            guard homeCurrency != oldValue else { return }
            refreshSpendingDerivedState()
        }
    }

    /// Foreign spending this month that could not be converted into
    /// `homeCurrency`, and is therefore missing from `totalSpent`. The budget
    /// screen should say so rather than imply the allowance is intact.
    public private(set) var unconvertedSpendByCurrency: [String: Decimal] = [:]

    /// True when last month's spending could not be read. Trends and
    /// predictions computed while this is set have no history behind them —
    /// which is different from a month in which nothing was spent, and the
    /// UI should not present the two the same way.
    public private(set) var isHistoryUnavailable = false
    public private(set) var insights: BudgetInsights?

    public private(set) var isLoading = false
    public private(set) var isSaving = false
    public private(set) var errorMessage: String?
    public private(set) var lastUpdatedAt: Date?

    public var isEditing = false
    public var editOverall: String = "0.00"
    public var editCategories: [BudgetCategoryRow] = []

    /// Held for the lifetime of the view model — releasing it unsubscribes.
    @ObservationIgnored private var appEventSubscription: AppEventSubscription?
    @ObservationIgnored private var currentMonthExpenses: [Expense] = []
    /// Last month's expenses — history for the spending prediction.
    @ObservationIgnored private var previousMonthExpenses: [Expense] = []
    public private(set) var isBuildingSuggestion = false

    /// CONNECTED ENGINES: the host points this at the recurring center so
    /// projections stop pretending the rest of the month's bills are ₹0.
    public var upcomingBillsAmountProvider: (() -> Decimal)?
    @ObservationIgnored private var lastUserId: String = ""
    @ObservationIgnored private var loadRequestID = 0
    @ObservationIgnored private var activeLoadTask: Task<Void, Never>?
    @ObservationIgnored private var lastSuccessfulMonth: String?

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
        referenceDateProvider: @escaping () -> Date = Date.init,
        eventBus: AppEventBus
    ) {
        self.month = month
        self.budgetService = budgetService
        self.expensesService = expensesService
        self.calendar = calendar
        self.referenceDateProvider = referenceDateProvider
        // TYPED BUS — see `AppEventBus`. The switch in `handleAppEvent` is
        // exhaustive, so a new `AppEvent` case breaks this file rather than
        // being silently ignored the way the untyped notification was.
        appEventSubscription = eventBus.subscribe { [weak self] event in
            self?.handleAppEvent(event)
        }
    }

    /// EXHAUSTIVE ON PURPOSE — no `default:`. See `DashboardViewModel`.
    private func handleAppEvent(_ event: AppEvent) {
        switch event {
        case .expenseAdded(let expense):
            handleExpenseMutation(.added(expense))
        case .expenseUpdated(let previous, let current):
            handleExpenseMutation(.updated(previous: previous, current: current))
        case .expenseDeleted(let expense):
            handleExpenseMutation(.deleted(expense))
        case .splitRecordChanged:
            // Budget progress counts `budgetAmount`, i.e. YOUR share. When a
            // split record changes, the expenses feature rewrites the linked
            // personal expense and that arrives here as `.expenseUpdated`.
            // Handling it twice would double-count.
            break
        }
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
        activeLoadTask?.cancel()
        loadRequestID += 1
        let requestID = loadRequestID
        let didChangeMonth = lastSuccessfulMonth != nil && lastSuccessfulMonth != month
        isLoading = true
        errorMessage = nil
        lastUserId = userId

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if requestID == self.loadRequestID {
                    self.isLoading = false
                }
            }

            do {
                let loaded = try await self.budgetService.loadBudget(userId: userId, month: self.month)
                guard requestID == self.loadRequestID else { return }
                if var data = loaded {
                    data = self.migrateBudgetKeys(data)
                    self.budget = data
                } else {
                    self.budget = loaded
                }

                if let expensesService = self.expensesService {
                    let expenses = try await expensesService.expenses(userId: userId, month: self.month)
                    guard requestID == self.loadRequestID else { return }
                    self.currentMonthExpenses = expenses
                    // Best-effort history for the prediction engine — a
                    // failure here must never block the budget itself.
                    if let prevMonth = MonthKeyNavigator.previousMonth(from: self.month, calendar: self.calendar) {
                        // Best-effort history for the prediction engine — a
                        // failure here must never block the budget itself.
                        // But "couldn't read last month" is NOT "you spent
                        // nothing last month": the flag lets trends and
                        // predictions say they have no basis rather than
                        // quietly reasoning over an empty month.
                        if let history = try? await expensesService.expenses(userId: userId, month: prevMonth) {
                            self.previousMonthExpenses = history
                            self.isHistoryUnavailable = false
                        } else {
                            self.previousMonthExpenses = []
                            self.isHistoryUnavailable = true
                        }
                    } else {
                        self.previousMonthExpenses = []
                        self.isHistoryUnavailable = false
                    }
                    guard requestID == self.loadRequestID else { return }
                    self.refreshSpendingDerivedState()
                } else {
                    self.currentMonthExpenses = []
                    self.refreshSpendingDerivedState()
                }
                self.recalculateInsights()
                self.lastSuccessfulMonth = self.month
                self.lastUpdatedAt = Date()
            } catch {
                guard requestID == self.loadRequestID else { return }
                if didChangeMonth {
                    self.clearMonthScopedState()
                }
                self.errorMessage = Self.userFacingMessage(from: error)
            }
        }
        activeLoadTask = task
        await task.value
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

    private func clearMonthScopedState() {
        budget = nil
        currentMonthExpenses = []
        spentByCategory = [:]
        totalSpent = 0
        unconvertedSpendByCurrency = [:]
        insights = nil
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
        guard let nextAvailable = availableCategories.first(where: { !usedNames.contains($0) }) else {
            errorMessage = "All categories are already in your budget."
            return
        }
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
                errorMessage = Strings.Budget.enterValidAmounts
                return false
            }
            categories[key] = amount
        }

        if categories.isEmpty {
            errorMessage = Strings.Budget.addAtLeastOne
            return false
        }

        isSaving = true
        defer { isSaving = false }
        errorMessage = nil

        let currency = budget?.currency ?? ExpenseSummaryCalculator.normalized(homeCurrency)
        let overall = categories.values.reduce(Decimal.zero, +)
        guard overall > 0, !overall.isNaN else {
            errorMessage = Strings.Budget.enterValidAmounts
            return false
        }
        let newBudget = BudgetData(
            overall: overall,
            categories: categories,
            currency: currency
        )

        do {
            try await retryWithBackoff { [budgetService, month] in
                try await budgetService.saveBudget(userId: userId, month: month, budget: newBudget)
            }
            AnalyticsTracker.shared.track(.budgetSet(month: month, categoryCount: newBudget.categories.count))
            budget = newBudget
            isEditing = false
            editCategories = []
            recalculateOverall()
            recalculateInsights()
            lastUpdatedAt = Date()
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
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
            AnalyticsTracker.shared.track(.budgetDeleted(month: month))
            budget = nil
            isEditing = false
            editCategories = []
            editOverall = "0.00"
            spentByCategory = [:]
            totalSpent = 0
            unconvertedSpendByCurrency = [:]
            insights = nil
            lastUpdatedAt = Date()
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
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
        // The intelligent projection (weekday patterns, history, recency)
        // rides along when we have expense data; the calculator falls back
        // to its linear estimate otherwise.
        let prediction = SpendingPredictionEngine.predict(
            currentMonthExpenses: currentMonthExpenses,
            historicalExpenses: previousMonthExpenses,
            upcomingRecurringAmount: upcomingBillsAmountProvider?() ?? 0,
            month: month,
            referenceDate: referenceDateProvider(),
            calendar: calendar,
            // ONE FINANCIAL BRAIN: Budget's forecast honours the same payday
            // Home and Plan already use — no conflicting advice.
            paydayDay: CashflowMemoryStore.shared.profile.primaryPaydayDay
        )
        insights = BudgetInsightsCalculator.calculate(
            month: month,
            budget: budget?.overall,
            spent: totalSpent,
            referenceDate: referenceDateProvider(),
            calendar: calendar,
            prediction: prediction
        )
    }

    // MARK: - Smart setup

    /// Rounds a suggested category amount UP to a friendly step, so the
    /// proposal reads like a human plan ("₹4,500"), not an audit ("₹4,387.23").
    static func friendlyCeil(_ value: Decimal) -> Decimal {
        let double = (value as NSDecimalNumber).doubleValue
        let step: Double = double < 500 ? 10 : (double < 5000 ? 50 : 100)
        return Decimal((double / step).rounded(.up) * step)
    }

    /// Builds edit rows from LAST month's real spending — every category
    /// you actually used, rounded up to friendly numbers. The user reviews
    /// and saves; nothing is written until they do.
    @discardableResult
    public func startEditingFromLastMonth(userId: String) async -> Bool {
        guard let expensesService, !isBuildingSuggestion else { return false }
        isBuildingSuggestion = true
        defer { isBuildingSuggestion = false }

        guard let prevMonth = MonthKeyNavigator.previousMonth(from: month, calendar: calendar),
              let expenses = try? await expensesService.expenses(userId: userId, month: prevMonth) else {
            errorMessage = "Couldn't read last month's spending."
            return false
        }

        let summary = BudgetSpendingCalculator.summarize(expenses, homeCurrency: homeCurrency)
        guard summary.totalSpent > 0 else {
            errorMessage = "No spending found last month to start from."
            return false
        }

        editCategories = summary.categoryTotals
            .sorted { $0.value > $1.value }
            .prefix(8)
            .map { entry in
                BudgetCategoryRow(
                    name: entry.key,
                    amount: NSDecimalNumber(decimal: Self.friendlyCeil(entry.value)).stringValue
                )
            }
        let overall = editCategories
            .compactMap { Decimal(string: $0.amount) }
            .reduce(Decimal.zero, +)
        editOverall = NSDecimalNumber(decimal: overall).stringValue
        isEditing = true
        return true
    }

    private func handleExpenseMutation(_ event: ExpenseMutationEvent) {
        guard !lastUserId.isEmpty else { return }

        let primaryExpense = event.primaryExpense
        guard primaryExpense.userId == lastUserId else { return }

        let didChange: Bool
        switch event {
        case .added(let expense):
            didChange = merge(expense)
        case .updated(let previous, let current):
            let removed = remove(previous)
            let added = merge(current)
            didChange = removed || added
        case .deleted(let expense):
            didChange = remove(expense)
        }

        guard didChange else { return }
        refreshSpendingDerivedState()
    }

    private func refreshSpendingDerivedState() {
        let summary = BudgetSpendingCalculator.summarize(currentMonthExpenses, homeCurrency: homeCurrency)
        spentByCategory = summary.categoryTotals
        totalSpent = summary.totalSpent
        unconvertedSpendByCurrency = summary.unconvertedTotalsByCurrency
        recalculateInsights()
    }

    private static func userFacingMessage(from error: Error) -> String {
        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        // Classified on status codes, not on English words in
        // `localizedDescription` — which is localized, so the old substring
        // check silently stopped recognising connectivity failures the moment
        // the device was set to any other language.
        if BackendFailureClassifier.isTransient(error) {
            return "Budget is showing saved data. Pull to refresh when you're back online."
        }
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }
        return fallback.isEmpty
            ? "Budget is showing saved data. Try again in a moment."
            : fallback
    }

    private func merge(_ expense: Expense) -> Bool {
        let expenseMonth = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date, calendar: calendar)
        guard expenseMonth == month else { return false }
        if let index = currentMonthExpenses.firstIndex(where: { $0.id == expense.id }) {
            currentMonthExpenses[index] = expense
        } else {
            currentMonthExpenses.append(expense)
        }
        return true
    }

    private func remove(_ expense: Expense) -> Bool {
        let expenseMonth = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date, calendar: calendar)
        guard expenseMonth == month else { return false }
        let originalCount = currentMonthExpenses.count
        currentMonthExpenses.removeAll { $0.id == expense.id }
        return currentMonthExpenses.count != originalCount
    }
}
