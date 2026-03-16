import Foundation
import Testing
@testable import SpendWiseNativeCore

struct MonthOverMonthInsightCalculatorTests {
    private func makeExpense(
        category: String,
        amount: Decimal,
        type: EntryType = .expense
    ) -> Expense {
        Expense(
            id: UUID().uuidString,
            userId: "u1",
            note: "test",
            category: category,
            amount: amount,
            currency: "USD",
            date: Date(),
            type: type
        )
    }

    @Test
    func categoriesInBothMonthsShowsDelta() {
        let current = [
            makeExpense(category: "food", amount: 200),
            makeExpense(category: "transport", amount: 50)
        ]
        let previous = [
            makeExpense(category: "food", amount: 150),
            makeExpense(category: "transport", amount: 80)
        ]

        let insights = MonthOverMonthInsightCalculator.calculate(
            currentExpenses: current,
            previousExpenses: previous
        )

        #expect(insights.count == 2)

        // food: +50 (up)
        let food = insights.first { $0.category == "food" }
        #expect(food != nil)
        #expect(food?.direction == .up)
        #expect(food?.absoluteDelta == 50)
        #expect(food?.percentChange != nil)
        let pct = food!.percentChange!
        #expect(Int(pct.rounded()) == 33) // 50/150 ≈ 33%

        // transport: -30 (down)
        let transport = insights.first { $0.category == "transport" }
        #expect(transport != nil)
        #expect(transport?.direction == .down)
        #expect(transport?.absoluteDelta == 30)
    }

    @Test
    func newCategoryHasNoPercentChange() {
        let current = [makeExpense(category: "shopping", amount: 100)]
        let previous: [Expense] = []

        let insights = MonthOverMonthInsightCalculator.calculate(
            currentExpenses: current,
            previousExpenses: previous
        )

        #expect(insights.count == 1)
        #expect(insights[0].category == "shopping")
        #expect(insights[0].direction == .up)
        #expect(insights[0].percentChange == nil) // no previous baseline
    }

    @Test
    func categoryOnlyInPreviousShowsDown() {
        let current: [Expense] = []
        let previous = [makeExpense(category: "rent", amount: 1000)]

        let insights = MonthOverMonthInsightCalculator.calculate(
            currentExpenses: current,
            previousExpenses: previous
        )

        #expect(insights.count == 1)
        #expect(insights[0].direction == .down)
        #expect(insights[0].absoluteDelta == 1000)
    }

    @Test
    func emptyExpensesReturnsEmpty() {
        let insights = MonthOverMonthInsightCalculator.calculate(
            currentExpenses: [],
            previousExpenses: []
        )
        #expect(insights.isEmpty)
    }

    @Test
    func limitCapsResults() {
        let current = [
            makeExpense(category: "food", amount: 500),
            makeExpense(category: "rent", amount: 1000),
            makeExpense(category: "transport", amount: 100),
            makeExpense(category: "shopping", amount: 200)
        ]
        let previous = [
            makeExpense(category: "food", amount: 300),
            makeExpense(category: "rent", amount: 900),
            makeExpense(category: "transport", amount: 150),
            makeExpense(category: "shopping", amount: 50)
        ]

        let insights = MonthOverMonthInsightCalculator.calculate(
            currentExpenses: current,
            previousExpenses: previous,
            limit: 2
        )

        #expect(insights.count == 2)
        // Should return top 2 by absolute delta: food(200), shopping(150)
        #expect(insights[0].absoluteDelta >= insights[1].absoluteDelta)
    }

    @Test
    func incomeExpensesAreExcluded() {
        let current = [
            makeExpense(category: "food", amount: 200),
            makeExpense(category: "salary", amount: 5000, type: .income)
        ]
        let previous = [
            makeExpense(category: "food", amount: 100)
        ]

        let insights = MonthOverMonthInsightCalculator.calculate(
            currentExpenses: current,
            previousExpenses: previous
        )

        // Only food should appear, not salary
        #expect(insights.count == 1)
        #expect(insights[0].category == "food")
    }
}
