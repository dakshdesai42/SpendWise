import Foundation

public struct MonthlyRecapCategory: Identifiable, Equatable, Sendable {
    public var id: String { category }
    public let category: String
    public let amount: Decimal

    public init(category: String, amount: Decimal) {
        self.category = category
        self.amount = amount
    }
}

public enum BudgetResultState: String, Equatable, Sendable {
    case notSet
    case underBudget
    case overBudget
    case onBudget
}

public struct MonthlyRecap: Equatable, Sendable {
    public let month: String
    public let totalIncome: Decimal
    public let totalSpent: Decimal
    public let recurringTotal: Decimal
    public let biggestOneOffExpense: Expense?
    public let topCategories: [MonthlyRecapCategory]
    public let savingsRate: Double?
    public let budgetDelta: Decimal?
    public let budgetResultState: BudgetResultState

    public init(
        month: String,
        totalIncome: Decimal,
        totalSpent: Decimal,
        recurringTotal: Decimal,
        biggestOneOffExpense: Expense?,
        topCategories: [MonthlyRecapCategory],
        savingsRate: Double?,
        budgetDelta: Decimal?,
        budgetResultState: BudgetResultState
    ) {
        self.month = month
        self.totalIncome = totalIncome
        self.totalSpent = totalSpent
        self.recurringTotal = recurringTotal
        self.biggestOneOffExpense = biggestOneOffExpense
        self.topCategories = topCategories
        self.savingsRate = savingsRate
        self.budgetDelta = budgetDelta
        self.budgetResultState = budgetResultState
    }
}
