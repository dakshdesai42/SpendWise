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
        )

        try await viewModel.load(userId: userId, month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.totalSpent == Decimal(string: "5.50")!)
        #expect(viewModel.transactionCount == 1)
        #expect(viewModel.upcomingBills.count >= 1)
        #expect(viewModel.upcomingBillsTotal >= Decimal(string: "950")!)
        #expect(viewModel.monthlyRecap != nil)
        #expect(viewModel.monthlyRecap?.topCategories.first?.category == "food")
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
        )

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
        )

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
        )

        try await viewModel.load(userId: userId, month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.activeGoals.isEmpty)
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
        )

        try await viewModel.load(userId: userId, month: "2026-03", referenceDate: referenceDate)

        // Goals error should not crash — falls back to empty
        #expect(viewModel.activeGoals.isEmpty)
    }

    @Test
    func expenseMutationsUpdateCurrentMonthTotalsWithoutReload() async throws {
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
        )

        try await viewModel.load(userId: userId, month: "2026-03", referenceDate: referenceDate)
        #expect(viewModel.totalSpent == 5)

        ExpenseMutationCenter.post(.added(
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
        ))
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
        )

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
        )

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
}
