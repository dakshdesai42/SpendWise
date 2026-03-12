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
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar)
        )

        try await viewModel.load(userId: "u1", month: "2026-03", referenceDate: referenceDate)

        #expect(viewModel.totalSpent == Decimal(string: "5.50")!)
        #expect(viewModel.transactionCount == 1)
        #expect(viewModel.upcomingBills.count >= 1)
        #expect(viewModel.upcomingBillsTotal >= Decimal(string: "950")!)
    }
}
