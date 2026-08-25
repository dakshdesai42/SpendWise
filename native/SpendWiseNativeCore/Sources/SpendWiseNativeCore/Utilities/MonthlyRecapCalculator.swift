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

        let summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: homeCurrency)
        let totalSpent = summary.totalSpent
        let totalIncome = summary.totalIncome
        let recurringTotal = expenseEntries
            .filter(\.isRecurring)
            .compactMap { ExpenseSummaryCalculator.spendingContribution($0, homeCurrency: homeCurrency) }
            .reduce(Decimal.zero, +)

        let biggestOneOffExpense = expenseEntries
            .filter { !$0.isRecurring }
            .filter { ExpenseSummaryCalculator.spendingContribution($0, homeCurrency: homeCurrency) != nil }
            .max { lhs, rhs in
                let lhsAmount = ExpenseSummaryCalculator.spendingContribution(lhs, homeCurrency: homeCurrency) ?? .zero
                let rhsAmount = ExpenseSummaryCalculator.spendingContribution(rhs, homeCurrency: homeCurrency) ?? .zero
                if lhsAmount == rhsAmount {
                    return lhs.date < rhs.date
                }
                return lhsAmount < rhsAmount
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
            guard let amount = ExpenseSummaryCalculator.spendingContribution(
                expense,
                homeCurrency: homeCurrency
            ) else { continue }
            let key = CategoryResolver.key(for: expense)
            totals[key, default: .zero] += amount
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
