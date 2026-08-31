import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
struct DashboardViewModelTests {
    private func settleMutationObserver() async {
        await Task.yield()
        await Task.yield()
    }

    @Test
    func loadCalculatesSpendingAndUpcomingTotals() async throws {
        let userId = "dashboard-load-user"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 11))!

        let expensesService = ExpensesServiceStub(expensesHandler: { requestedUserId, _ in
            guard requestedUserId == userId else { return [] }
            return [
                Expense(
                    id: "e1",
                    userId: userId,
                    note: "Coffee",
                    category: "food",
                    amount: Decimal(string: "5.50")!,
                    currency: "USD",
                    date: referenceDate,
                    type: .expense
                ),
                Expense(
                    id: "e2",
                    userId: userId,
                    note: "Paycheck",
                    category: "salary",
                    amount: Decimal(string: "1200")!,
                    currency: "USD",
                    date: referenceDate,
                    type: .income
                )
            ]
        })

        let recurringService = RecurringServiceStub(recurringRulesHandler: { requestedUserId in
            guard requestedUserId == userId else { return [] }
            return [
                RecurringRule(
                    id: "r1",
                    userId: userId,
                    note: "Rent",
                    amount: Decimal(string: "950")!,
                    category: "rent",
                    currency: "USD",
                    frequency: .monthly,
                    startDate: calendar.date(from: DateComponents(year: 2026, month: 3, day: 1))!
                )
            ]
        })

        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService,
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar),
            referenceDateProvider: { referenceDate }
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        try await viewModel.load(userId: userId, month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.totalSpent == Decimal(string: "5.50")!)
        #expect(viewModel.transactionCount == 1)
        #expect(viewModel.upcomingBills.count >= 1)
        #expect(viewModel.upcomingBillsTotal >= Decimal(string: "950")!)
        #expect(viewModel.monthlyRecap != nil)
        #expect(viewModel.monthlyRecap?.topCategories.first?.category == "food")
    }

    @Test
    func dashboardTotalsTodayAndWeekNeverRelabelForeignMoney() async throws {
        let userId = "dashboard-currency-user"
        let now = Date()
        let month = MonthKeyFormatter.monthKey(for: now)
        let current = [
            Expense(
                id: "converted-spend", userId: userId, note: "Dinner", category: "food",
                amount: 5_000, amountHome: 60, currency: "INR", date: now,
                month: month, type: .expense
            ),
            Expense(
                id: "unconverted-spend", userId: userId, note: "Taxi", category: "transport",
                amount: 3_000, currency: "INR", date: now,
                month: month, type: .expense
            ),
            Expense(
                id: "converted-income", userId: userId, note: "Pay", category: "salary",
                amount: 8_000, amountHome: 96, currency: "INR", date: now,
                month: month, type: .income
            ),
            Expense(
                id: "unconverted-income", userId: userId, note: "Bonus", category: "salary",
                amount: 2_000, currency: "INR", date: now,
                month: month, type: .income
            )
        ]
        let expensesService = ExpensesServiceStub(expensesHandler: { _, requestedMonth in
            requestedMonth == month ? current : []
        })
        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: RecurringServiceStub(recurringRulesHandler: { _ in [] }),
            referenceDateProvider: { now }
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        try await viewModel.load(
            userId: userId,
            month: month,
            referenceDate: now,
            currencyCode: "USD"
        )

        #expect(viewModel.totalSpent == 60)
        #expect(viewModel.totalIncome == 96)
        #expect(viewModel.todaySpent == 60)
        #expect(viewModel.lastSevenDays.reduce(Decimal.zero) { $0 + $1.total } == 60)
        #expect(viewModel.unconvertedSpendByCurrency == ["INR": 3_000])
        #expect(viewModel.unconvertedIncomeByCurrency == ["INR": 2_000])
    }

    @Test
    func loadBuildsBudgetInsightsWhenBudgetExists() async throws {
        let userId = "dashboard-budget-user"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15))!

        let expensesService = ExpensesServiceStub(expensesHandler: { requestedUserId, _ in
            guard requestedUserId == userId else { return [] }
            return [
                Expense(
                    id: "e1",
                    userId: userId,
                    note: "Rent",
                    category: "rent",
                    amount: Decimal(string: "700")!,
                    currency: "USD",
                    date: referenceDate,
                    type: .expense
                )
            ]
        })

        let recurringService = RecurringServiceStub(recurringRulesHandler: { _ in [] })
        let budgetService = BudgetServiceStub(budgetHandler: { _, _ in Decimal(string: "1000")! })

        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService,
            budgetService: budgetService,
            referenceDateProvider: { referenceDate }
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        try await viewModel.load(userId: userId, month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.budgetInsights != nil)
        #expect(viewModel.budgetInsights?.safeToSpendToday != nil)
    }

    @Test
    func loadPopulatesActiveGoalsFilteredAndSortedByProgress() async throws {
        let userId = "dashboard-goals-user"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15))!

        let expensesService = ExpensesServiceStub(expensesHandler: { _, _ in [] })
        let recurringService = RecurringServiceStub(recurringRulesHandler: { _ in [] })

        let goals = [
            SavingsGoal(id: "g1", userId: userId, name: "Vacation", targetAmount: 2000, currentSaved: 500, isActive: true),   // 25%
            SavingsGoal(id: "g2", userId: userId, name: "Laptop", targetAmount: 1000, currentSaved: 800, isActive: true),      // 80%
            SavingsGoal(id: "g3", userId: userId, name: "Archived", targetAmount: 500, currentSaved: 500, isActive: false),    // inactive
        ]
        let goalsService = GoalsDataServiceStub(loadGoalsHandler: { requestedUserId in
            requestedUserId == userId ? goals : []
        })

        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService,
            goalsService: goalsService,
            referenceDateProvider: { referenceDate }
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        try await viewModel.load(userId: userId, month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.activeGoals.count == 2) // inactive filtered out
        #expect(viewModel.activeGoals[0].id == "g2") // 80% progress first
        #expect(viewModel.activeGoals[1].id == "g1") // 25% progress second
    }

    @Test
    func loadReturnsEmptyGoalsWhenServiceNotProvided() async throws {
        let userId = "dashboard-empty-goals-user"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15))!

        let expensesService = ExpensesServiceStub(expensesHandler: { _, _ in [] })
        let recurringService = RecurringServiceStub(recurringRulesHandler: { _ in [] })

        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService,
            referenceDateProvider: { referenceDate }
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        try await viewModel.load(userId: userId, month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.activeGoals.isEmpty)
    }

    @Test
    func loadTrendsUsesMonthlySummariesInsteadOfHistoricalRawExpenses() async throws {
        let userId = "dashboard-summary-trends-user"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15))!
        let recorder = DashboardRequestRecorder()
        let summaries: [String: MonthlySummary] = [
            "2026-01": trendSummary(spent: 100, income: 10),
            "2026-02": trendSummary(spent: 200, income: 20),
            "2026-03": trendSummary(spent: 300, income: 30),
            "2026-04": trendSummary(spent: 400, income: 40),
            "2026-05": trendSummary(spent: 500, income: 50),
            "2026-06": trendSummary(spent: 600, income: 60),
        ]

        let expensesService = ExpensesServiceStub(
            expensesHandler: { _, month in
                await recorder.recordExpenseMonth(month)
                if month == "2026-06" {
                    return [
                        Expense(
                            id: "current",
                            userId: userId,
                            note: "Lunch",
                            category: "food",
                            amount: 12,
                            currency: "USD",
                            date: referenceDate,
                            month: "2026-06",
                            type: .expense
                        )
                    ]
                }
                return []
            },
            monthlySummaryHandler: { _, month in
                await recorder.recordSummaryMonth(month)
                return summaries[month] ?? .empty
            }
        )
        let recurringService = RecurringServiceStub(recurringRulesHandler: { _ in [] })
        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService,
            referenceDateProvider: { referenceDate }
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        try await viewModel.load(userId: userId, month: "2026-06", referenceDate: referenceDate)

        let summaryMonths = await recorder.summaryMonths()
        let rawExpenseMonths = await recorder.expenseMonths()

        #expect(Set(summaryMonths) == Set(["2026-01", "2026-02", "2026-03", "2026-04", "2026-05", "2026-06"]))
        #expect(!rawExpenseMonths.contains("2026-01"))
        #expect(!rawExpenseMonths.contains("2026-02"))
        #expect(!rawExpenseMonths.contains("2026-03"))
        #expect(!rawExpenseMonths.contains("2026-04"))
        #expect(viewModel.monthlyTrends.map(\.spending) == [100, 200, 300, 400, 500, 600])
        #expect(viewModel.monthlyTrends.map(\.income) == [10, 20, 30, 40, 50, 60])
    }

    @Test
    func loadGoalsSilentlyHandlesServiceError() async throws {
        let userId = "dashboard-goal-error-user"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15))!

        let expensesService = ExpensesServiceStub(expensesHandler: { _, _ in [] })
        let recurringService = RecurringServiceStub(recurringRulesHandler: { _ in [] })
        let goalsService = GoalsDataServiceStub(loadGoalsHandler: { requestedUserId in
            guard requestedUserId == userId else { return [] }
            throw NSError(domain: "test", code: 1)
        })

        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService,
            goalsService: goalsService,
            referenceDateProvider: { referenceDate }
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        try await viewModel.load(userId: userId, month: "2026-03", referenceDate: referenceDate)

        // Goals error should not crash — falls back to empty
        #expect(viewModel.activeGoals.isEmpty)
    }

    @Test
    func expenseMutationsUpdateCurrentMonthTotalsWithoutReload() async throws {
        let bus = AppEventBus()
        let userId = "dashboard-mutation-user"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15))!

        let expensesService = ExpensesServiceStub(expensesHandler: { requestedUserId, month in
            guard requestedUserId == userId else { return [] }
            guard month == "2026-03" else { return [] }
            return [
                Expense(
                    id: "e1",
                    userId: userId,
                    note: "Coffee",
                    category: "food",
                    amount: Decimal(string: "5")!,
                    currency: "USD",
                    date: referenceDate,
                    month: "2026-03",
                    type: .expense
                )
            ]
        })
        let recurringService = RecurringServiceStub(recurringRulesHandler: { _ in [] })

        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService,
            referenceDateProvider: { referenceDate }
        // This test drives the bus, so it holds the same instance the view
        // model listens on. Reaching for the process-global
        // `ExpenseMutationCenter.post` would also deliver into every other
        // suite running concurrently — which is what made several tests here
        // fail depending on scheduling rather than on the code.
        , eventBus: bus, snapshotStore: SnapshotStore.temporary())

        try await viewModel.load(userId: userId, month: "2026-03", referenceDate: referenceDate)
        #expect(viewModel.totalSpent == 5)

        bus.post(ExpenseMutationEvent.added(
            Expense(
                id: "e2",
                userId: userId,
                note: "Lunch",
                category: "food",
                amount: Decimal(string: "7")!,
                currency: "USD",
                date: referenceDate,
                month: "2026-03",
                type: .expense
            )
        ).appEvent)
        await settleMutationObserver()

        #expect(viewModel.totalSpent == 12)
        #expect(viewModel.transactionCount == 2)
        #expect(viewModel.categoryBreakdown.first?.amount == 12)
        #expect(viewModel.recentExpenses.count == 2)
    }

    @Test
    func loadSetsErrorMessageOnFailure() async {
        let userId = "dashboard-load-error-user"
        let expensesService = ExpensesServiceStub(expensesHandler: { requestedUserId, _ in
            guard requestedUserId == userId else { return [] }
            throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Dashboard refresh failed"])
        })
        let recurringService = RecurringServiceStub(recurringRulesHandler: { _ in [] })

        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        await #expect(throws: Error.self) {
            try await viewModel.load(userId: userId, month: "2026-03")
        }
        #expect(viewModel.errorMessage == "Dashboard refresh failed")
        #expect(viewModel.isLoading == false)
    }

    @Test
    func markBillPaidSetsErrorMessageOnFailure() async throws {
        let userId = "dashboard-bill-error-user"
        let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)
        let expensesService = ExpensesServiceStub(expensesHandler: { _, _ in [] })
        let recurringService = RecurringServiceStub(
            recurringRulesHandler: { _ in
                [
                    RecurringRule(
                        id: "rule-1",
                        userId: userId,
                        note: "Rent",
                        amount: 900,
                        category: "rent",
                        currency: "USD",
                        frequency: .monthly,
                        startDate: referenceDate
                    )
                ]
            },
            markOccurrencePaidHandler: { _, _ in
                throw NSError(domain: "test", code: 2, userInfo: [NSLocalizedDescriptionKey: "Couldn't update bill"])
            }
        )

        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        try await viewModel.load(userId: userId, month: "2023-11", referenceDate: referenceDate)
        let bill = UpcomingBill(
            recurringRuleId: "rule-1",
            dueDate: referenceDate,
            amount: 900,
            currency: "USD",
            category: "rent",
            categoryId: nil,
            note: "Rent"
        )

        await viewModel.markBillPaid(bill: bill)

        #expect(viewModel.errorMessage == "Couldn't update bill")
        #expect(viewModel.isProcessingBillAction == false)
    }

    private func trendSummary(spent: Decimal, income: Decimal) -> MonthlySummary {
        MonthlySummary(
            categoryTotals: [:],
            totalSpent: spent,
            totalSpentHome: spent,
            totalIncome: income,
            transactionCount: 1
        )
    }
}

private actor DashboardRequestRecorder {
    private var recordedExpenseMonths: [String] = []
    private var recordedSummaryMonths: [String] = []

    func recordExpenseMonth(_ month: String) {
        recordedExpenseMonths.append(month)
    }

    func recordSummaryMonth(_ month: String) {
        recordedSummaryMonths.append(month)
    }

    func expenseMonths() -> [String] {
        recordedExpenseMonths
    }

    func summaryMonths() -> [String] {
        recordedSummaryMonths
    }
}
