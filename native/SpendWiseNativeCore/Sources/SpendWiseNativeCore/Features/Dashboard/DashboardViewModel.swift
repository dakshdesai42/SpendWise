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
    public private(set) var merchantInsights: [MerchantInsight] = []
    public private(set) var avoidableSpendSummary: AvoidableSpendSummary?
    public private(set) var activeGoals: [SavingsGoal] = []
    public private(set) var isProcessingBillAction = false
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public private(set) var lastUpdatedAt: Date?

    @ObservationIgnored private var expenseMutationObserver: NSObjectProtocol?
    @ObservationIgnored private var currentMonthExpenses: [Expense] = []
    @ObservationIgnored private var previousMonthExpenses: [Expense] = []

    /// Gates for expensive derived sections. The host view toggles these when the corresponding
    /// collapsible section is expanded, so we don't waste CPU computing insights the user cannot see.
    /// Flipping false → true triggers an on-demand recompute of just that section.
    @ObservationIgnored public var shouldComputeMerchantInsights: Bool = false {
        didSet {
            guard shouldComputeMerchantInsights, !oldValue, !currentMonthExpenses.isEmpty else { return }
            merchantInsights = MerchantIntelligenceCalculator.calculate(
                currentExpenses: currentMonthExpenses,
                previousExpenses: previousMonthExpenses
            )
        }
    }
    @ObservationIgnored public var shouldComputeAvoidableSpend: Bool = false {
        didSet {
            guard shouldComputeAvoidableSpend, !oldValue, !currentMonthExpenses.isEmpty else { return }
            avoidableSpendSummary = AvoidableSpendCalculator.calculate(
                currentExpenses: currentMonthExpenses,
                previousExpenses: previousMonthExpenses
            )
        }
    }
    @ObservationIgnored private var loadRequestID = 0
    @ObservationIgnored private var activeLoadTask: Task<Void, Never>?
    @ObservationIgnored private var lastSuccessfulMonth: String?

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
        if p < 0.7 { return Strings.Dashboard.onTrack }
        if p < 0.9 { return Strings.Dashboard.watchIt }
        if p < 1.0 { return Strings.Dashboard.almostThere }
        return Strings.Dashboard.overBudget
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
        expenseMutationObserver = NotificationCenter.default.addObserver(
            forName: ExpenseMutationCenter.notificationName,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let event = ExpenseMutationCenter.event(from: notification) else { return }
            Task { @MainActor [weak self] in
                self?.handleExpenseMutation(event)
            }
        }
    }

    deinit {
        if let expenseMutationObserver {
            NotificationCenter.default.removeObserver(expenseMutationObserver)
        }
    }

    public func load(
        userId: String,
        month: String,
        referenceDate: Date = Date(),
        currencyCode: String = "USD"
    ) async throws {
        activeLoadTask?.cancel()
        activeLoadTask = nil
        loadRequestID += 1
        let requestID = loadRequestID
        isLoading = true
        errorMessage = nil
        defer {
            if requestID == loadRequestID {
                isLoading = false
            }
        }

        let didChangeMonth = lastSuccessfulMonth != nil && lastSuccessfulMonth != month
        let previousTrends = monthlyTrends
        let previousInsights = monthOverMonthInsights
        let previousGoals = activeGoals
        let previousPreviousMonthExpenses = previousMonthExpenses

        lastUserId = userId
        lastMonth = month
        lastCurrencyCode = currencyCode

        do {
            var didHaveSupplementaryFailure = false
            scheduleRecurringAutoPost(userId: userId, month: month)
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
            let loadedMonthlyBudget = try await loadedBudget
            guard requestID == loadRequestID else { return }
            monthlyBudget = loadedMonthlyBudget
            currentMonthExpenses = expenses

            refreshCurrentMonthDerivedState(referenceDate: referenceDate, currencyCode: currencyCode)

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

            async let trendsResult = loadTrends(userId: userId, currentMonth: month, homeCurrency: currencyCode)
            async let previousExpensesResult: Result<[Expense], Error> = {
                guard let prevMonth else { return .success([]) }
                do {
                    return .success(try await expensesService.expenses(userId: userId, month: prevMonth))
                } catch {
                    return .failure(error)
                }
            }()
            async let goalsResult: Result<[SavingsGoal], Error> = {
                guard let svc = capturedGoalsService else { return .success([]) }
                do {
                    let goals = try await svc.loadGoals(userId: userId)
                    return .success(goals.filter(\.isActive).sorted { $0.progress > $1.progress })
                } catch {
                    return .failure(error)
                }
            }()

            let (trendPoints, trendsFailed) = await trendsResult
            let previousMonthLoad = await previousExpensesResult
            let loadedGoalsResult = await goalsResult
            guard requestID == loadRequestID else { return }

            monthlyTrends = trendsFailed ? (didChangeMonth ? [] : previousTrends) : trendPoints
            didHaveSupplementaryFailure = didHaveSupplementaryFailure || trendsFailed

            switch previousMonthLoad {
            case .success(let previousExpenses):
                if prevMonth != nil {
                    previousMonthExpenses = previousExpenses
                    monthOverMonthInsights = MonthOverMonthInsightCalculator.calculate(
                        currentExpenses: capturedExpenses,
                        previousExpenses: previousExpenses
                    )
                } else {
                    previousMonthExpenses = []
                    monthOverMonthInsights = []
                }
            case .failure:
                previousMonthExpenses = didChangeMonth ? [] : previousPreviousMonthExpenses
                monthOverMonthInsights = didChangeMonth ? [] : previousInsights
                didHaveSupplementaryFailure = true
            }

            switch loadedGoalsResult {
            case .success(let goals):
                activeGoals = goals
            case .failure:
                activeGoals = previousGoals
                didHaveSupplementaryFailure = true
            }

            if didHaveSupplementaryFailure {
                errorMessage = "Home is showing the latest core totals. Some supporting sections need another refresh."
            }
            lastSuccessfulMonth = month
            lastUpdatedAt = Date()

            // Write snapshot for home screen widget
            WidgetDataWriter.writeSnapshot(
                expenses: currentMonthExpenses,
                monthlyBudget: monthlyBudget,
                currencyCode: currencyCode
            )
        } catch {
            guard requestID == loadRequestID else { return }
            if didChangeMonth {
                clearMonthScopedState()
            }
            errorMessage = Self.userFacingMessage(from: error)
            throw error
        }
    }

    private func loadTrends(userId: String, currentMonth: String, homeCurrency: String) async -> ([MonthlyTrendPoint], Bool) {
        let calendar = Calendar.current
        var months: [String] = []
        var cursor = currentMonth

        for _ in 0..<6 {
            months.insert(cursor, at: 0)
            cursor = MonthKeyNavigator.previousMonth(from: cursor, calendar: calendar) ?? cursor
        }

        let shortFormatter = DateFormatter()
        shortFormatter.dateFormat = "MMM"

        // Load all 6 months in parallel and surface failure instead of quietly zeroing them out.
        let service = expensesService
        let loadedData = await withTaskGroup(of: (String, Result<[Expense], Error>).self) { group in
            for m in months {
                group.addTask {
                    do {
                        let expenses = try await service.expenses(userId: userId, month: m)
                        return (m, .success(expenses))
                    } catch {
                        return (m, .failure(error))
                    }
                }
            }
            var results: [String: [Expense]] = [:]
            var hadFailure = false
            for await (month, result) in group {
                switch result {
                case .success(let expenses):
                    results[month] = expenses
                case .failure:
                    hadFailure = true
                }
            }
            return (results, hadFailure)
        }

        let (expensesByMonth, hadFailure) = loadedData
        guard !hadFailure else {
            return ([], true)
        }

        var points: [MonthlyTrendPoint] = []
        for m in months {
            let expenses = expensesByMonth[m] ?? []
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
        return (points, false)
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

    private func scheduleRecurringAutoPost(userId: String, month: String) {
        let service = recurringService
        Task(priority: .utility) {
            do {
                try await service.autoPost(userId: userId, month: month)
            } catch {
                // Keep dashboard data loading responsive; the next explicit refresh can retry.
            }
        }
    }

    // MARK: - Bill Actions

    public func markBillPaid(bill: UpcomingBill, customAmount: Decimal? = nil) async {
        guard !isProcessingBillAction, !lastUserId.isEmpty else { return }
        isProcessingBillAction = true
        defer { isProcessingBillAction = false }
        errorMessage = nil

        do {
            try await recurringService.markOccurrencePaid(userId: lastUserId, bill: bill, customAmount: customAmount)
            do {
                try await load(userId: lastUserId, month: lastMonth, currencyCode: lastCurrencyCode)
            } catch {
                // `load` already updates `errorMessage`.
            }
            await onBillActionCompleted?()
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
        }
    }

    public func skipBill(bill: UpcomingBill) async {
        guard !isProcessingBillAction, !lastUserId.isEmpty else { return }
        isProcessingBillAction = true
        defer { isProcessingBillAction = false }
        errorMessage = nil

        do {
            try await recurringService.skipOccurrence(
                userId: lastUserId,
                recurringRuleId: bill.recurringRuleId,
                dueDate: bill.dueDate
            )
            do {
                try await load(userId: lastUserId, month: lastMonth, currencyCode: lastCurrencyCode)
            } catch {
                // `load` already updates `errorMessage`.
            }
            await onBillActionCompleted?()
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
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

    private func handleExpenseMutation(_ event: ExpenseMutationEvent) {
        guard !lastUserId.isEmpty else { return }

        let primaryExpense = event.primaryExpense
        guard primaryExpense.userId == lastUserId else { return }

        var needsCurrentRefresh = false

        switch event {
        case .added(let expense):
            needsCurrentRefresh = merge(expense, into: &currentMonthExpenses, forMonth: lastMonth) || needsCurrentRefresh
            needsCurrentRefresh = merge(expense, into: &previousMonthExpenses, forMonth: previousMonthKey) || needsCurrentRefresh
            adjustTrendPoint(for: expense, isRemoval: false)
        case .updated(let previous, let current):
            needsCurrentRefresh = applyUpdate(previous: previous, current: current, into: &currentMonthExpenses, forMonth: lastMonth) || needsCurrentRefresh
            needsCurrentRefresh = applyUpdate(previous: previous, current: current, into: &previousMonthExpenses, forMonth: previousMonthKey) || needsCurrentRefresh
            adjustTrendPoint(for: previous, isRemoval: true)
            adjustTrendPoint(for: current, isRemoval: false)
        case .deleted(let expense):
            needsCurrentRefresh = remove(expense, from: &currentMonthExpenses, forMonth: lastMonth) || needsCurrentRefresh
            needsCurrentRefresh = remove(expense, from: &previousMonthExpenses, forMonth: previousMonthKey) || needsCurrentRefresh
            adjustTrendPoint(for: expense, isRemoval: true)
        }

        guard needsCurrentRefresh else { return }
        refreshCurrentMonthDerivedState(referenceDate: referenceDateProvider(), currencyCode: lastCurrencyCode)
    }

    private var previousMonthKey: String? {
        MonthKeyNavigator.previousMonth(from: lastMonth, calendar: Calendar.current)
    }

    private func refreshCurrentMonthDerivedState(referenceDate: Date, currencyCode: String) {
        let summary = ExpenseSummaryCalculator.summarize(currentMonthExpenses, homeCurrency: currencyCode)
        let budgetSummary = BudgetSpendingCalculator.summarize(currentMonthExpenses)
        totalSpent = summary.totalSpent
        budgetSpent = budgetSummary.totalSpent
        totalIncome = summary.totalIncome
        transactionCount = summary.transactionCount
        budgetInsights = BudgetInsightsCalculator.calculate(
            month: lastMonth,
            budget: monthlyBudget,
            spent: budgetSummary.totalSpent,
            referenceDate: referenceDate,
            calendar: Calendar.current
        )
        monthlyRecap = MonthlyRecapCalculator.calculate(
            month: lastMonth,
            expenses: currentMonthExpenses,
            monthlyBudget: monthlyBudget,
            budgetSpent: budgetSummary.totalSpent,
            homeCurrency: currencyCode
        )
        categoryBreakdown = summary.categoryTotals
            .map { (category: $0.key, amount: $0.value) }
            .sorted { $0.amount > $1.amount }
        recentExpenses = Array(
            currentMonthExpenses
                .filter { $0.type == .expense }
                .sorted { $0.date > $1.date }
                .prefix(5)
        )

        if previousMonthKey != nil {
            monthOverMonthInsights = MonthOverMonthInsightCalculator.calculate(
                currentExpenses: currentMonthExpenses,
                previousExpenses: previousMonthExpenses
            )
        } else {
            monthOverMonthInsights = []
        }

        if shouldComputeMerchantInsights {
            merchantInsights = MerchantIntelligenceCalculator.calculate(
                currentExpenses: currentMonthExpenses,
                previousExpenses: previousMonthExpenses
            )
        } else {
            merchantInsights = []
        }

        if shouldComputeAvoidableSpend {
            avoidableSpendSummary = AvoidableSpendCalculator.calculate(
                currentExpenses: currentMonthExpenses,
                previousExpenses: previousMonthExpenses
            )
        } else {
            avoidableSpendSummary = nil
        }

        WidgetDataWriter.writeSnapshot(
            expenses: currentMonthExpenses,
            monthlyBudget: monthlyBudget,
            currencyCode: currencyCode
        )
    }

    private func clearMonthScopedState() {
        totalSpent = 0
        budgetSpent = 0
        totalIncome = 0
        transactionCount = 0
        monthlyBudget = nil
        budgetInsights = nil
        monthlyRecap = nil
        categoryBreakdown = []
        recentExpenses = []
        monthlyTrends = []
        monthOverMonthInsights = []
        merchantInsights = []
        avoidableSpendSummary = nil
        currentMonthExpenses = []
        previousMonthExpenses = []
    }

    private func adjustTrendPoint(for expense: Expense, isRemoval: Bool) {
        let expenseMonth = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date, calendar: .current)
        guard let index = monthlyTrends.firstIndex(where: { $0.month == expenseMonth }) else {
            return
        }

        let signedAmount = isRemoval ? -expense.amount : expense.amount
        let existing = monthlyTrends[index]
        let updated = MonthlyTrendPoint(
            month: existing.month,
            label: existing.label,
            spending: expense.type == .expense ? existing.spending + signedAmount : existing.spending,
            income: expense.type == .income ? existing.income + signedAmount : existing.income
        )
        monthlyTrends[index] = updated
    }

    private static func userFacingMessage(from error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }

        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallback.isEmpty {
            return fallback
        }
        return "Something went wrong."
    }

    private func merge(_ expense: Expense, into expenses: inout [Expense], forMonth targetMonth: String?) -> Bool {
        guard let targetMonth else { return false }
        let expenseMonth = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date, calendar: .current)
        guard expenseMonth == targetMonth else { return false }

        if let index = expenses.firstIndex(where: { $0.id == expense.id }) {
            expenses[index] = expense
        } else {
            expenses.append(expense)
        }
        expenses.sort { lhs, rhs in
            if lhs.date == rhs.date {
                return lhs.id > rhs.id
            }
            return lhs.date > rhs.date
        }
        return true
    }

    private func remove(_ expense: Expense, from expenses: inout [Expense], forMonth targetMonth: String?) -> Bool {
        guard let targetMonth else { return false }
        let expenseMonth = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date, calendar: .current)
        guard expenseMonth == targetMonth else { return false }

        let originalCount = expenses.count
        expenses.removeAll { $0.id == expense.id }
        return expenses.count != originalCount
    }

    private func applyUpdate(previous: Expense, current: Expense, into expenses: inout [Expense], forMonth targetMonth: String?) -> Bool {
        let removed = remove(previous, from: &expenses, forMonth: targetMonth)
        let added = merge(current, into: &expenses, forMonth: targetMonth)
        return removed || added
    }
}
