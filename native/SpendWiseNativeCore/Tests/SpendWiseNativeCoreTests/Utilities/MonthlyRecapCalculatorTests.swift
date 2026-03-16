import Foundation
import Testing
@testable import SpendWiseNativeCore

struct MonthlyRecapCalculatorTests {
    @Test
    func calculateBuildsExpectedRecapMetrics() {
        let calendar = Calendar(identifier: .gregorian)
        let date = calendar.date(from: DateComponents(year: 2026, month: 3, day: 12))!
        let entries: [Expense] = [
            Expense(
                id: "e1",
                userId: "u1",
                note: "Paycheck",
                category: "salary",
                amount: Decimal(string: "3000")!,
                currency: "USD",
                date: date,
                month: "2026-03",
                type: .income
            ),
            Expense(
                id: "e2",
                userId: "u1",
                note: "Rent",
                category: "rent",
                amount: Decimal(string: "1200")!,
                currency: "USD",
                date: date,
                month: "2026-03",
                type: .expense,
                isRecurring: true,
                recurringId: "r1"
            ),
            Expense(
                id: "e3",
                userId: "u1",
                note: "Groceries",
                category: "food",
                amount: Decimal(string: "200")!,
                currency: "USD",
                date: date,
                month: "2026-03",
                type: .expense
            )
        ]

        let recap = MonthlyRecapCalculator.calculate(
            month: "2026-03",
            expenses: entries,
            monthlyBudget: Decimal(string: "1800")
        )

        #expect(recap != nil)
        #expect(recap?.totalIncome == Decimal(string: "3000")!)
        #expect(recap?.totalSpent == Decimal(string: "1400")!)
        #expect(recap?.recurringTotal == Decimal(string: "1200")!)
        #expect(recap?.budgetResultState == .underBudget)
        #expect(recap?.biggestOneOffExpense?.id == "e3")
        #expect(recap?.topCategories.first?.category == "rent")
    }
}
