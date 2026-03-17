import Foundation
import Observation

public struct MonthlyTrendPoint: Identifiable, Equatable {
    public var id: String { month }
    public let month: String
    public let label: String
    public let spending: Decimal
    public let income: Decimal

    public init(month: String, label: String, spending: Decimal, income: Decimal) {
        self.month = month
        self.label = label
        self.spending = spending
        self.income = income
    }
}

@MainActor
@Observable
public final class DashboardViewModel {
    public private(set) var totalSpent: Decimal = 0
    public private(set) var budgetSpent: Decimal = 0
    public private(set) var totalIncome: Decimal = 0
    public private(set) var transactionCount: Int = 0
    public private(set) var upcomingBills: [UpcomingBill] = []
    public private(set) var upcomingBillsTotal: Decimal = 0
    public private(set) var monthlyBudget: Decimal?
    public private(set) var budgetInsights: BudgetInsights?
    public private(set) var monthlyRecap: MonthlyRecap?
    public private(set) var categoryBreakdown: [(category: String, amount: Decimal)] = []
    public private(set) var recentExpenses: [Expense] = []
    public private(set) var monthlyTrends: [MonthlyTrendPoint] = []
    public private(set) var monthOverMonthInsights: [MonthOverMonthInsight] = []
    public private(set) var activeGoals: [SavingsGoal] = []
    public private(set) var isProcessingBillAction = false

    /// User's category entities, set by the host so display layers can resolve
    /// category keys to current names/icons (handles renames of system categories).
    public var userCategories: [SpendCategory] = [] {
        didSet { rebuildCategoryLookup() }
    }

    /// Cached lookup: canonical key → display name. Rebuilt when userCategories changes.
    private var categoryNameCache: [String: String] = [:]

    private func rebuildCategoryLookup() {
        var cache: [String: String] = [:]
        for cat in userCategories {
            cache[cat.id] = cat.name.capitalized
            let nameKey = cat.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if cache[nameKey] == nil {
                cache[nameKey] = cat.name.capitalized
            }
        }
        categoryNameCache = cache
    }

    /// Set by the host view so the iOS layer can re-sync notifications after a bill action.
    public var onBillActionCompleted: (() async -> Void)?

    // Stored during load() so bill actions and category edits can reload
    public private(set) var lastUserId: String = ""
    public private(set) var lastMonth: String = ""
    public private(set) var lastCurrencyCode: String = "USD"

    public var budgetProgress: Double {
        guard let budget = monthlyBudget, budget > 0 else { return 0 }
        return NSDecimalNumber(decimal: budgetSpent).doubleValue / NSDecimalNumber(decimal: budget).doubleValue
    }

    public var budgetStatusLabel: String {
        let p = budgetProgress
        if p < 0.7 { return "On Track" }
        if p < 0.9 { return "Watch It" }
        if p < 1.0 { return "Almost There" }
        return "Over Budget"
    }

    private let expensesService: ExpensesService
    private let recurringService: RecurringService
    private let budgetService: BudgetService?
    private let goalsService: (any GoalsDataService)?
    private let upcomingBillsCalculator: UpcomingBillsCalculator
    private let referenceDateProvider: () -> Date

    public init(
        expensesService: ExpensesService,
        recurringService: RecurringService,
        budgetService: BudgetService? = nil,
        goalsService: (any GoalsDataService)? = nil,
        upcomingBillsCalculator: UpcomingBillsCalculator = UpcomingBillsCalculator(),
        referenceDateProvider: @escaping () -> Date = Date.init
    ) {
        self.expensesService = expensesService
        self.recurringService = recurringService
        self.budgetService = budgetService
        self.goalsService = goalsService
        self.upcomingBillsCalculator = upcomingBillsCalculator
        self.referenceDateProvider = referenceDateProvider
    }

    public func load(
        userId: String,
        month: String,
        referenceDate: Date = Date(),
        currencyCode: String = "USD"
    ) async throws {
        lastUserId = userId
        lastMonth = month
        lastCurrencyCode = currencyCode

        try await recurringService.autoPost(userId: userId, month: month)
        async let loadedExpenses = expensesService.expenses(userId: userId, month: month)
        async let loadedRules = recurringService.recurringRules(userId: userId)
        async let loadedSkippedKeys = loadSkippedOccurrenceKeys(
            userId: userId,
            from: referenceDate,
            daysAhead: 30
        )
        async let loadedBudget = loadBudget(userId: userId, month: month)

        let expenses = try await loadedExpenses
        let recurringRules = try await loadedRules
        let skippedKeys = try await loadedSkippedKeys
        monthlyBudget = try await loadedBudget

        let summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: currencyCode)
        let budgetSummary = BudgetSpendingCalculator.summarize(expenses)
        totalSpent = summary.totalSpent
        budgetSpent = budgetSummary.totalSpent
        totalIncome = summary.totalIncome
        transactionCount = summary.transactionCount
        budgetInsights = BudgetInsightsCalculator.calculate(
            month: month,
            budget: monthlyBudget,
            spent: budgetSummary.totalSpent,
            referenceDate: referenceDateProvider(),
            calendar: Calendar.current
        )
        monthlyRecap = MonthlyRecapCalculator.calculate(
            month: month,
            expenses: expenses,
            monthlyBudget: monthlyBudget,
            budgetSpent: budgetSummary.totalSpent,
            homeCurrency: currencyCode
        )

        categoryBreakdown = summary.categoryTotals
            .map { (category: $0.key, amount: $0.value) }
            .sorted { $0.amount > $1.amount }

        recentExpenses = Array(
            expenses
                .filter { $0.type == .expense }
                .sorted { $0.date > $1.date }
                .prefix(5)
        )

        upcomingBills = upcomingBillsCalculator.calculate(
            rules: recurringRules,
            from: referenceDate,
            daysAhead: 30,
            skippedOccurrenceKeys: skippedKeys
        )
        upcomingBillsTotal = upcomingBills.reduce(Decimal.zero) { partial, item in
            partial + item.amount
        }

        // Load trends, month-over-month, and goals in parallel
        let calendar = Calendar.current
        let prevMonth = MonthKeyNavigator.previousMonth(from: month, calendar: calendar)
        let capturedExpenses = expenses
        let capturedGoalsService = goalsService

        async let trendsTask: Void = loadTrends(userId: userId, currentMonth: month, homeCurrency: currencyCode)
        async let momExpenses = {
            guard let prevMonth else { return [Expense]() }
            return (try? await expensesService.expenses(userId: userId, month: prevMonth)) ?? []
        }()
        async let goalsResult = {
            guard let svc = capturedGoalsService else { return [SavingsGoal]() }
            return (try? await svc.loadGoals(userId: userId))?.filter(\.isActive).sorted { $0.progress > $1.progress } ?? []
        }()

        _ = await trendsTask
        let previousExpenses = await momExpenses
        activeGoals = await goalsResult

        if prevMonth != nil {
            monthOverMonthInsights = MonthOverMonthInsightCalculator.calculate(
                currentExpenses: capturedExpenses,
                previousExpenses: previousExpenses
            )
        } else {
            monthOverMonthInsights = []
        }

        // Write snapshot for home screen widget
        WidgetDataWriter.writeSnapshot(
            expenses: expenses,
            monthlyBudget: monthlyBudget,
            currencyCode: currencyCode
        )
    }

    private func loadTrends(userId: String, currentMonth: String, homeCurrency: String) async {
        let calendar = Calendar.current
        var months: [String] = []
        var cursor = currentMonth

        for _ in 0..<6 {
            months.insert(cursor, at: 0)
            cursor = MonthKeyNavigator.previousMonth(from: cursor, calendar: calendar) ?? cursor
        }

        let shortFormatter = DateFormatter()
        shortFormatter.dateFormat = "MMM"

        // Load all 6 months in parallel instead of sequentially
        let service = expensesService
        let loadedData = await withTaskGroup(of: (String, [Expense]).self) { group in
            for m in months {
                group.addTask {
                    let expenses = (try? await service.expenses(userId: userId, month: m)) ?? []
                    return (m, expenses)
                }
            }
            var results: [String: [Expense]] = [:]
            for await (month, expenses) in group {
                results[month] = expenses
            }
            return results
        }

        var points: [MonthlyTrendPoint] = []
        for m in months {
            let expenses = loadedData[m] ?? []
            let spending = expenses.filter { $0.type == .expense }.reduce(Decimal.zero) {
                $0 + $1.amount
            }
            let income = expenses.filter { $0.type == .income }.reduce(Decimal.zero) {
                $0 + $1.amount
            }
            let label: String
            if let date = MonthKeyNavigator.date(from: m, calendar: calendar) {
                label = shortFormatter.string(from: date)
            } else {
                label = m
            }
            points.append(MonthlyTrendPoint(month: m, label: label, spending: spending, income: income))
        }
        monthlyTrends = points
    }

    private func loadSkippedOccurrenceKeys(
        userId: String,
        from referenceDate: Date,
        daysAhead: Int
    ) async throws -> Set<String> {
        guard let skipService = recurringService as? RecurringSkipService else { return [] }
        return try await skipService.skippedOccurrenceKeys(
            userId: userId,
            from: referenceDate,
            daysAhead: daysAhead
        )
    }

    private func loadBudget(userId: String, month: String) async throws -> Decimal? {
        guard let service = budgetService else { return nil }
        return try await service.monthlyBudget(userId: userId, month: month)
    }

    // MARK: - Bill Actions

    public func markBillPaid(bill: UpcomingBill) async {
        guard !isProcessingBillAction, !lastUserId.isEmpty else { return }
        isProcessingBillAction = true
        defer { isProcessingBillAction = false }

        do {
            try await recurringService.markOccurrencePaid(userId: lastUserId, bill: bill)
            try? await load(userId: lastUserId, month: lastMonth, currencyCode: lastCurrencyCode)
            await onBillActionCompleted?()
        } catch {
            // Silently handle — the bill will remain in the list
        }
    }

    public func skipBill(bill: UpcomingBill) async {
        guard !isProcessingBillAction, !lastUserId.isEmpty else { return }
        isProcessingBillAction = true
        defer { isProcessingBillAction = false }

        do {
            try await recurringService.skipOccurrence(
                userId: lastUserId,
                recurringRuleId: bill.recurringRuleId,
                dueDate: bill.dueDate
            )
            try? await load(userId: lastUserId, month: lastMonth, currencyCode: lastCurrencyCode)
            await onBillActionCompleted?()
        } catch {
            // Silently handle — the bill will remain in the list
        }
    }

    // MARK: - Category Lookup

    /// Resolves a category key (system ID or name) to a display name using the
    /// user's actual category entities. Falls back to `CategoryIcon.info` for
    /// legacy/string lookups when no entity match is found.
    public func categoryDisplayName(for key: String) -> String {
        // O(1) lookup from cached dictionary
        if let cached = categoryNameCache[key] {
            return cached
        }
        let normalized = key.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = categoryNameCache[normalized] {
            return cached
        }
        // Fall back to the static icon mapper
        return CategoryIcon.info(for: key).label
    }
}
