import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
struct DashboardViewModelTests {
    @Test
    func loadCalculatesSpendingAndUpcomingTotals() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 11))!

        let expensesService = ExpensesServiceStub(expensesHandler: { _, _ in
            [
                Expense(
                    id: "e1",
                    userId: "u1",
                    note: "Coffee",
                    category: "food",
                    amount: Decimal(string: "5.50")!,
                    currency: "USD",
                    date: referenceDate,
                    type: .expense
                ),
                Expense(
                    id: "e2",
                    userId: "u1",
                    note: "Paycheck",
                    category: "salary",
                    amount: Decimal(string: "1200")!,
                    currency: "USD",
                    date: referenceDate,
                    type: .income
                )
            ]
        })

        let recurringService = RecurringServiceStub(recurringRulesHandler: { _ in
            [
                RecurringRule(
                    id: "r1",
                    userId: "u1",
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

        try await viewModel.load(userId: "u1", month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.totalSpent == Decimal(string: "5.50")!)
        #expect(viewModel.transactionCount == 1)
        #expect(viewModel.upcomingBills.count >= 1)
        #expect(viewModel.upcomingBillsTotal >= Decimal(string: "950")!)
        #expect(viewModel.monthlyRecap != nil)
        #expect(viewModel.monthlyRecap?.topCategories.first?.category == "food")
    }

    @Test
    func loadBuildsBudgetInsightsWhenBudgetExists() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15))!

        let expensesService = ExpensesServiceStub(expensesHandler: { _, _ in
            [
                Expense(
                    id: "e1",
                    userId: "u1",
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

        try await viewModel.load(userId: "u1", month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.budgetInsights != nil)
        #expect(viewModel.budgetInsights?.safeToSpendToday != nil)
    }

    @Test
    func loadPopulatesActiveGoalsFilteredAndSortedByProgress() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15))!

        let expensesService = ExpensesServiceStub(expensesHandler: { _, _ in [] })
        let recurringService = RecurringServiceStub(recurringRulesHandler: { _ in [] })

        let goals = [
            SavingsGoal(id: "g1", userId: "u1", name: "Vacation", targetAmount: 2000, currentSaved: 500, isActive: true),   // 25%
            SavingsGoal(id: "g2", userId: "u1", name: "Laptop", targetAmount: 1000, currentSaved: 800, isActive: true),      // 80%
            SavingsGoal(id: "g3", userId: "u1", name: "Archived", targetAmount: 500, currentSaved: 500, isActive: false),    // inactive
        ]
        let goalsService = GoalsDataServiceStub(loadGoalsHandler: { _ in goals })

        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService,
            goalsService: goalsService,
            referenceDateProvider: { referenceDate }
        )

        try await viewModel.load(userId: "u1", month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.activeGoals.count == 2) // inactive filtered out
        #expect(viewModel.activeGoals[0].id == "g2") // 80% progress first
        #expect(viewModel.activeGoals[1].id == "g1") // 25% progress second
    }

    @Test
    func loadReturnsEmptyGoalsWhenServiceNotProvided() async throws {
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

        try await viewModel.load(userId: "u1", month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.activeGoals.isEmpty)
    }

    @Test
    func loadGoalsSilentlyHandlesServiceError() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 3, day: 15))!

        let expensesService = ExpensesServiceStub(expensesHandler: { _, _ in [] })
        let recurringService = RecurringServiceStub(recurringRulesHandler: { _ in [] })
        let goalsService = GoalsDataServiceStub(loadGoalsHandler: { _ in
            throw NSError(domain: "test", code: 1)
        })

        let viewModel = DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService,
            goalsService: goalsService,
            referenceDateProvider: { referenceDate }
        )

        try await viewModel.load(userId: "u1", month: "2026-03", referenceDate: referenceDate)

        // Goals error should not crash — falls back to empty
        #expect(viewModel.activeGoals.isEmpty)
    }
}
