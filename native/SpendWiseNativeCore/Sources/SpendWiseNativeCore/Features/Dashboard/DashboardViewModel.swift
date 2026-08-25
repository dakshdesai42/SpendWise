import Foundation
import Observation

public struct DailySpend: Identifiable, Equatable, Sendable {
    public let date: Date
    public let total: Decimal

    public var id: Date { date }

    public init(date: Date, total: Decimal) {
        self.date = date
        self.total = total
    }
}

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
    public private(set) var unconvertedSpendByCurrency: [String: Decimal] = [:]
    public private(set) var unconvertedIncomeByCurrency: [String: Decimal] = [:]
    public private(set) var transactionCount: Int = 0
    public private(set) var upcomingBills: [UpcomingBill] = []

    /// PERSONAL CASHFLOW MEMORY: "after known bills and goals, you can
    /// safely spend ₹X until payday." Computed from state this VM already
    /// carries + the on-device cashflow profile. nil until a budget exists.
    public var cashflowVerdict: CashflowVerdict? {
        guard unconvertedSpendByCurrency.isEmpty else { return nil }
        guard let budget = monthlyBudget, budget > 0 else { return nil }
        let reserve = activeGoals
            .filter { !$0.isCompleted && $0.deadline != nil }
            .compactMap(\.requiredPerDay)
            .reduce(Decimal.zero, +)
        return CashflowCalculator.verdict(
            profile: CashflowMemoryStore.shared.profile,
            budgetRemaining: budget - budgetSpent,
            upcomingBills: upcomingBills,
            goalDailyReserve: reserve
        )
    }
    public private(set) var upcomingBillsTotal: Decimal = 0
    public private(set) var monthlyBudget: Decimal?
    public private(set) var budgetInsights: BudgetInsights?
    public private(set) var monthlyRecap: MonthlyRecap?
    public private(set) var categoryBreakdown: [(category: String, amount: Decimal)] = []
    public private(set) var recentExpenses: [Expense] = []
    /// Everything logged today (expenses only) — Home's "Today" diary.
    public private(set) var todayExpenses: [Expense] = []
    /// Today's convertible spending, denominated in `lastCurrencyCode`.
    public private(set) var todaySpent: Decimal = 0
    /// Spending per day for the trailing 7 days (oldest first). Spans the
    /// month boundary using the previous month's expenses when needed.
    public private(set) var lastSevenDays: [DailySpend] = []
    public private(set) var monthlyTrends: [MonthlyTrendPoint] = []
    public private(set) var monthOverMonthInsights: [MonthOverMonthInsight] = []
    public private(set) var merchantInsights: [MerchantInsight] = []
    public private(set) var avoidableSpendSummary: AvoidableSpendSummary?
    public private(set) var activeGoals: [SavingsGoal] = []
    public private(set) var isProcessingBillAction = false
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public private(set) var lastUpdatedAt: Date?

    /// Set when the live feed drops. Home falls back to pull-to-refresh
    /// rather than showing an error over real content.
    public private(set) var liveErrorMessage: String?
    /// True while the displayed month is backed by a live listener.
    public var isLive: Bool { liveSubscription != nil }

    @ObservationIgnored private var liveSubscription: LiveSubscription?
    /// userId + month currently observed.
    @ObservationIgnored private var liveKey: String?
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
                previousExpenses: previousMonthExpenses,
                homeCurrency: lastCurrencyCode
            )
        }
    }
    @ObservationIgnored public var shouldComputeAvoidableSpend: Bool = false {
        didSet {
            guard shouldComputeAvoidableSpend, !oldValue, !currentMonthExpenses.isEmpty else { return }
            avoidableSpendSummary = AvoidableSpendCalculator.calculate(
                currentExpenses: currentMonthExpenses,
                previousExpenses: previousMonthExpenses,
                homeCurrency: lastCurrencyCode
            )
        }
    }
    @ObservationIgnored private var loadRequestID = 0
    /// Perf funnel: home_load_time_ms fires once per session, on the first
    /// successful load only (later loads are refreshes, not "opening Home").
    @ObservationIgnored private var hasTrackedFirstLoadTime = false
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
    private let snapshotStore: SnapshotStore
    /// Held for the lifetime of the view model — releasing it unsubscribes.
    @ObservationIgnored private var appEventSubscription: AppEventSubscription?

    public init(
        expensesService: ExpensesService,
        recurringService: RecurringService,
        budgetService: BudgetService? = nil,
        goalsService: (any GoalsDataService)? = nil,
        upcomingBillsCalculator: UpcomingBillsCalculator = UpcomingBillsCalculator(),
        referenceDateProvider: @escaping () -> Date = Date.init,
        eventBus: AppEventBus,
        // Injectable for the same reason `eventBus` is: the default is a
        // PROCESS-GLOBAL store, so a view model in one test paints from the
        // snapshot another test just wrote. That produced failures which
        // moved with scheduling rather than with the code.
        snapshotStore: SnapshotStore
    ) {
        self.expensesService = expensesService
        self.recurringService = recurringService
        self.budgetService = budgetService
        self.goalsService = goalsService
        self.upcomingBillsCalculator = upcomingBillsCalculator
        self.referenceDateProvider = referenceDateProvider
        self.snapshotStore = snapshotStore
        // TYPED BUS. This was a NotificationCenter observer that cast an `Any`
        // payload and returned silently when the cast failed — so a new kind
        // of event reached Home as nothing at all, with no error anywhere.
        // `handleAppEvent` switches exhaustively, so adding a case to
        // `AppEvent` now breaks THIS FILE at compile time.
        appEventSubscription = eventBus.subscribe { [weak self] event in
            self?.handleAppEvent(event)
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
        let loadStartedAt = Date()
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

        // LAUNCH SPEED: on a cold start, paint Home from the last saved
        // snapshot instantly — real content, milliseconds, no spinner-first
        // frame. The network load below then refreshes it in place (and the
        // sync strip is already honest about that).
        if currentMonthExpenses.isEmpty,
           let cached = DashboardSnapshotCache.load(userId: userId, month: month, store: snapshotStore) {
            monthlyBudget = cached.monthlyBudget
            currentMonthExpenses = cached.expenses
            refreshCurrentMonthDerivedState(referenceDate: referenceDate, currencyCode: cached.currencyCode)
        }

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
                        previousExpenses: previousExpenses,
                        homeCurrency: currencyCode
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
                errorMessage = Strings.Dashboard.partialRefreshFailed
            }
            // Previous-month expenses just arrived — refresh the 7-day strip
            // so its window is correct across the month boundary.
            recomputeLastSevenDays(referenceDate: referenceDate)
            lastSuccessfulMonth = month
            publishCurrentMonthState(userId: userId, month: month, currencyCode: currencyCode)

            if !hasTrackedFirstLoadTime {
                hasTrackedFirstLoadTime = true
                let ms = Int(Date().timeIntervalSince(loadStartedAt) * 1000)
                AnalyticsTracker.shared.track(.homeLoadTime(ms: ms))
            }

            // Keep the month current without pull-to-refresh, when the
            // service supports it. Started only after a successful load so
            // the listener never races the first paint.
            startLiveUpdates(userId: userId, month: month)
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

        // Load compact monthly aggregates instead of six full months of raw
        // expense documents. Home only needs totals for this chart; raw rows
        // are reserved for the current/previous month sections that need them.
        let service = expensesService
        let loadedData = await withTaskGroup(of: (String, Result<MonthlySummary, Error>).self) { group in
            for m in months {
                group.addTask {
                    do {
                        let summary = try await service.monthlySummary(userId: userId, month: m)
                        // The aggregate is written by a data service with no
                        // session, so its headline is denominated in the
                        // MONTH's currency, not necessarily this viewer's.
                        // Re-express it here, where the home currency is known.
                        return (m, .success(summary.reconciled(to: homeCurrency)))
                    } catch {
                        return (m, .failure(error))
                    }
                }
            }
            var results: [String: MonthlySummary] = [:]
            var hadFailure = false
            for await (month, result) in group {
                switch result {
                case .success(let summary):
                    results[month] = summary
                case .failure:
                    hadFailure = true
                }
            }
            return (results, hadFailure)
        }

        let (summariesByMonth, hadFailure) = loadedData
        guard !hadFailure else {
            return ([], true)
        }

        var points: [MonthlyTrendPoint] = []
        for m in months {
            let summary = summariesByMonth[m] ?? .empty
            let label: String
            if let date = MonthKeyNavigator.date(from: m, calendar: calendar) {
                label = shortFormatter.string(from: date)
            } else {
                label = m
            }
            points.append(MonthlyTrendPoint(
                month: m,
                label: label,
                spending: summary.totalSpentHome,
                income: summary.totalIncome
            ))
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

    public func endOfDayReviewSnapshot(
        referenceDate: Date = Date(),
        currencyCode: String? = nil
    ) -> EndOfDayReviewSnapshot {
        let calendar = Calendar.current
        let todayExpenses = currentMonthExpenses.filter {
            $0.type == .expense && calendar.isDate($0.date, inSameDayAs: referenceDate)
        }

        let home = currencyCode ?? lastCurrencyCode
        let total = todayExpenses
            .compactMap { ExpenseSummaryCalculator.spendingContribution($0, homeCurrency: home) }
            .reduce(Decimal.zero, +)
        let categoryTotals = todayExpenses.reduce(into: [String: Decimal]()) { totals, expense in
            guard let amount = ExpenseSummaryCalculator.spendingContribution(
                expense,
                homeCurrency: home
            ) else { return }
            totals[expense.category, default: Decimal.zero] += amount
        }
        let merchantTotals = todayExpenses.reduce(into: [String: Decimal]()) { totals, expense in
            guard let amount = ExpenseSummaryCalculator.spendingContribution(
                expense,
                homeCurrency: home
            ) else { return }
            totals[expense.cleanedMerchantName, default: Decimal.zero] += amount
        }

        let topCategoryName = categoryTotals
            .max { $0.value < $1.value }
            .map { categoryDisplayName(for: $0.key) }
        let topMerchantName = merchantTotals
            .max { $0.value < $1.value }
            .map { $0.key }
        let uncategorizedCount = todayExpenses.filter {
            let category = $0.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return category.isEmpty || category == "other"
        }.count

        return EndOfDayReviewSnapshot(
            expenseCount: todayExpenses.count,
            totalSpent: total,
            currencyCode: currencyCode ?? lastCurrencyCode,
            topCategoryName: topCategoryName,
            topMerchantName: topMerchantName,
            uncategorizedCount: uncategorizedCount,
            possibleSplitCount: todayExpenses.filter(isPossibleSplitCandidate).count
        )
    }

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

    private func isPossibleSplitCandidate(_ expense: Expense) -> Bool {
        let category = expense.category.lowercased()
        let merchant = expense.cleanedMerchantName.lowercased()
        let note = expense.note.lowercased()
        let combined = "\(merchant) \(note)"

        if expense.isRecurring { return false }
        if ["subscription", "health", "education"].contains(category) { return false }

        let socialCategories: Set<String> = [
            "food", "dining", "restaurant", "transport", "travel",
            "entertainment", "rent", "shopping"
        ]
        if socialCategories.contains(category) { return true }

        let socialSignals = [
            "dinner", "lunch", "brunch", "cafe", "coffee", "pizza",
            "restaurant", "bar", "uber", "lyft", "taxi", "cab", "hotel",
            "airbnb", "tickets", "movie", "groceries", "party"
        ]
        return socialSignals.contains { combined.contains($0) }
    }

    /// The single entry point from `AppEventBus`.
    ///
    /// EXHAUSTIVE ON PURPOSE — no `default:` clause. Adding a case to
    /// `AppEvent` must fail to compile here, so whoever adds it is forced to
    /// decide what Home does about it. A `default` would restore exactly the
    /// silent-drop behaviour the typed bus exists to remove.
    private func handleAppEvent(_ event: AppEvent) {
        switch event {
        case .expenseAdded(let expense):
            handleExpenseMutation(.added(expense))
        case .expenseUpdated(let previous, let current):
            handleExpenseMutation(.updated(previous: previous, current: current))
        case .expenseDeleted(let expense):
            handleExpenseMutation(.deleted(expense))
        case .splitRecordChanged:
            // Home reads `budgetAmount`, which the expenses feature updates on
            // the linked personal expense — that edit arrives as its own
            // `.expenseUpdated`. Nothing to do here, stated explicitly so the
            // next reader knows it was considered rather than forgotten.
            break
        }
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

    // MARK: - Live updates

    /// Starts (or moves) the live feed for the displayed month. Repeated
    /// calls for the month already observed are a no-op; switching months
    /// tears the old listener down first.
    public func startLiveUpdates(userId: String, month observedMonth: String) {
        guard !userId.isEmpty, !observedMonth.isEmpty else { return }
        let key = "\(userId)|\(observedMonth)"
        guard key != liveKey else { return }
        stopLiveUpdates()

        let subscription = expensesService.observeExpenses(
            userId: userId,
            month: observedMonth,
            onUpdate: { [weak self] serverExpenses in
                Task { @MainActor [weak self] in
                    self?.applyLiveExpenses(serverExpenses, userId: userId, month: observedMonth)
                }
            },
            onError: { [weak self] message in
                Task { @MainActor [weak self] in
                    // Losing the listener drops Home back to pull-to-refresh,
                    // which is where it used to live. Not an error screen.
                    self?.liveErrorMessage = message
                }
            }
        )

        guard let subscription else { return }
        liveSubscription = subscription
        liveKey = key
    }

    public func stopLiveUpdates() {
        liveSubscription?.cancel()
        liveSubscription = nil
        liveKey = nil
        liveErrorMessage = nil
    }

    /// Server truth for the displayed month, applied wholesale.
    ///
    /// Unlike `handleExpenseMutation` — which patches a single local edit
    /// into place — this replaces the month, because the snapshot IS the
    /// month: a Plaid import, another device, or a deletion elsewhere all
    /// arrive this way.
    private func applyLiveExpenses(_ serverExpenses: [Expense], userId: String, month liveMonth: String) {
        guard liveKey == "\(userId)|\(liveMonth)", lastMonth == liveMonth else { return }
        guard serverExpenses != currentMonthExpenses else { return }

        // Reference date is read now, not captured when the listener was
        // created — a session left open past midnight must not keep
        // computing "today" against yesterday. Same reasoning as
        // `handleExpenseMutation`.
        let referenceDate = referenceDateProvider()
        currentMonthExpenses = serverExpenses
        refreshCurrentMonthDerivedState(referenceDate: referenceDate, currencyCode: lastCurrencyCode)
        recomputeLastSevenDays(referenceDate: referenceDate)
        publishCurrentMonthState(userId: userId, month: liveMonth, currencyCode: lastCurrencyCode)
        liveErrorMessage = nil
    }

    /// Everything that has to happen after `currentMonthExpenses` changes:
    /// persist the launch snapshot, stamp freshness, and refresh the home
    /// screen widget. Shared by the one-shot load and the live feed so the
    /// widget cannot silently fall behind the app.
    private func publishCurrentMonthState(userId: String, month: String, currencyCode: String) {
        DashboardSnapshotCache.save(
            userId: userId,
            month: month,
            currencyCode: currencyCode,
            expenses: currentMonthExpenses,
            monthlyBudget: monthlyBudget,
            store: snapshotStore
        )
        lastUpdatedAt = Date()
        WidgetDataWriter.writeSnapshot(
            expenses: currentMonthExpenses,
            monthlyBudget: monthlyBudget,
            currencyCode: currencyCode,
            safeToSpendToday: budgetInsights?.safeToSpendToday,
            upcomingBills: upcomingBills,
            weekBars: lastSevenDays.map(\.total),
            momPercentChange: monthOverMonthTotalPercent
        )
    }

    private func refreshCurrentMonthDerivedState(referenceDate: Date, currencyCode: String) {
        let summary = ExpenseSummaryCalculator.summarize(currentMonthExpenses, homeCurrency: currencyCode)
        let budgetSummary = BudgetSpendingCalculator.summarize(currentMonthExpenses, homeCurrency: currencyCode)
        totalSpent = summary.totalSpent
        budgetSpent = budgetSummary.totalSpent
        totalIncome = summary.totalIncome
        unconvertedSpendByCurrency = summary.unconvertedTotalsByCurrency
        unconvertedIncomeByCurrency = summary.unconvertedIncomeTotalsByCurrency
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
        let calendar = Calendar.current
        todayExpenses = currentMonthExpenses
            .filter { $0.type == .expense && calendar.isDateInToday($0.date) }
            .sorted { $0.date > $1.date }
        todaySpent = todayExpenses
            .compactMap { ExpenseSummaryCalculator.spendingContribution($0, homeCurrency: currencyCode) }
            .reduce(Decimal.zero, +)
        recomputeLastSevenDays(referenceDate: referenceDate)

        if previousMonthKey != nil {
            monthOverMonthInsights = MonthOverMonthInsightCalculator.calculate(
                currentExpenses: currentMonthExpenses,
                previousExpenses: previousMonthExpenses,
                homeCurrency: currencyCode
            )
        } else {
            monthOverMonthInsights = []
        }

        if shouldComputeMerchantInsights {
            merchantInsights = MerchantIntelligenceCalculator.calculate(
                currentExpenses: currentMonthExpenses,
                previousExpenses: previousMonthExpenses,
                homeCurrency: currencyCode
            )
        } else {
            merchantInsights = []
        }

        if shouldComputeAvoidableSpend {
            avoidableSpendSummary = AvoidableSpendCalculator.calculate(
                currentExpenses: currentMonthExpenses,
                previousExpenses: previousMonthExpenses,
                homeCurrency: currencyCode
            )
        } else {
            avoidableSpendSummary = nil
        }

        WidgetDataWriter.writeSnapshot(
            expenses: currentMonthExpenses,
            monthlyBudget: monthlyBudget,
            currencyCode: currencyCode,
            safeToSpendToday: budgetInsights?.safeToSpendToday,
            upcomingBills: upcomingBills,
            weekBars: lastSevenDays.map(\.total),
            momPercentChange: monthOverMonthTotalPercent
        )
    }

    /// Total spend this month vs last, as a signed percent (-12 = 12% less).
    /// Uses the full expense rows because older server aggregates do not carry
    /// enough conversion provenance to prove their currency is safe.
    public var monthOverMonthTotalPercent: Double? {
        let current = ExpenseSummaryCalculator.summarize(
            currentMonthExpenses,
            homeCurrency: lastCurrencyCode
        )
        let previous = ExpenseSummaryCalculator.summarize(
            previousMonthExpenses,
            homeCurrency: lastCurrencyCode
        )
        guard current.unconvertedTotalsByCurrency.isEmpty,
              previous.unconvertedTotalsByCurrency.isEmpty,
              previous.totalSpent > 0 else { return nil }
        let ratio = NSDecimalNumber(decimal: current.totalSpent).doubleValue
            / NSDecimalNumber(decimal: previous.totalSpent).doubleValue
        return (ratio - 1) * 100
    }

    /// Trailing 7-day spend, ending at `referenceDate`. Uses both the
    /// current and previous month's expenses so the window is accurate in
    /// the first week of a month.
    private func recomputeLastSevenDays(referenceDate: Date) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: referenceDate)

        var totals: [Date: Decimal] = [:]
        for expense in currentMonthExpenses + previousMonthExpenses where expense.type == .expense {
            guard let amount = ExpenseSummaryCalculator.spendingContribution(
                expense,
                homeCurrency: lastCurrencyCode
            ) else { continue }
            let day = calendar.startOfDay(for: expense.date)
            totals[day, default: .zero] += amount
        }

        lastSevenDays = (0..<7).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return DailySpend(date: day, total: totals[day] ?? .zero)
        }
    }

    private func clearMonthScopedState() {
        totalSpent = 0
        budgetSpent = 0
        totalIncome = 0
        unconvertedSpendByCurrency = [:]
        unconvertedIncomeByCurrency = [:]
        transactionCount = 0
        monthlyBudget = nil
        budgetInsights = nil
        monthlyRecap = nil
        categoryBreakdown = []
        recentExpenses = []
        todayExpenses = []
        todaySpent = 0
        lastSevenDays = []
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

        let contribution: Decimal?
        switch expense.type {
        case .expense:
            contribution = ExpenseSummaryCalculator.spendingContribution(
                expense,
                homeCurrency: lastCurrencyCode
            )
        case .income:
            contribution = ExpenseSummaryCalculator.incomeContribution(
                expense,
                homeCurrency: lastCurrencyCode
            )
        }
        guard let contribution else { return }
        let signedAmount = isRemoval ? -contribution : contribution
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
        return "Home is showing saved data. Pull to refresh when the connection settles."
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
