import Foundation

public enum MonthlyRecapCalculator {
    public static func calculate(
        month: String,
        expenses: [Expense],
        monthlyBudget: Decimal?,
        budgetSpent: Decimal? = nil,
        homeCurrency: String = "USD"
    ) -> MonthlyRecap? {
        let expenseEntries = expenses.filter { $0.type == .expense }
        let incomeEntries = expenses.filter { $0.type == .income }
        guard !expenseEntries.isEmpty || !incomeEntries.isEmpty else { return nil }

        let totalSpent = expenseEntries.reduce(Decimal.zero) { partial, expense in
            partial + expense.amount
        }
        let totalIncome = incomeEntries.reduce(Decimal.zero) { partial, income in
            partial + income.amount
        }
        let recurringTotal = expenseEntries.filter(\.isRecurring).reduce(Decimal.zero) { partial, expense in
            partial + expense.amount
        }

        let biggestOneOffExpense = expenseEntries
            .filter { !$0.isRecurring }
            .max { lhs, rhs in
                if lhs.amount == rhs.amount {
                    return lhs.date < rhs.date
                }
                return lhs.amount < rhs.amount
            }

        let topCategories = topCategoryTotals(expenses: expenseEntries, homeCurrency: homeCurrency)

        let savingsRate: Double?
        if totalIncome > .zero {
            let net = totalIncome - totalSpent
            let incomeValue = NSDecimalNumber(decimal: totalIncome).doubleValue
            let netValue = NSDecimalNumber(decimal: net).doubleValue
            savingsRate = incomeValue > 0 ? netValue / incomeValue : nil
        } else {
            savingsRate = nil
        }

        let budgetDelta: Decimal?
        let budgetResultState: BudgetResultState
        if let monthlyBudget {
            let delta = monthlyBudget - (budgetSpent ?? totalSpent)
            budgetDelta = delta
            if delta == .zero {
                budgetResultState = .onBudget
            } else if delta > .zero {
                budgetResultState = .underBudget
            } else {
                budgetResultState = .overBudget
            }
        } else {
            budgetDelta = nil
            budgetResultState = .notSet
        }

        return MonthlyRecap(
            month: month,
            totalIncome: totalIncome,
            totalSpent: totalSpent,
            recurringTotal: recurringTotal,
            biggestOneOffExpense: biggestOneOffExpense,
            topCategories: topCategories,
            savingsRate: savingsRate,
            budgetDelta: budgetDelta,
            budgetResultState: budgetResultState
        )
    }

    private static func topCategoryTotals(expenses: [Expense], homeCurrency: String) -> [MonthlyRecapCategory] {
        var totals: [String: Decimal] = [:]
        for expense in expenses {
            let key = CategoryResolver.key(for: expense)
            totals[key, default: .zero] += expense.amount
        }
        return totals
            .map { MonthlyRecapCategory(category: $0.key, amount: $0.value) }
            .sorted { lhs, rhs in
                if lhs.amount == rhs.amount {
                    return lhs.category < rhs.category
                }
                return lhs.amount > rhs.amount
            }
    }
}
