import Foundation

@MainActor
final class BudgetsViewModel: ObservableObject {
    @Published var budget: Budget?
    @Published var summary: MonthlySummary?
    @Published var isLoading = true
    @Published var showBudgetForm = false
    @Published var budgetStep: BudgetStep = .overall

    private let budgetService = BudgetService()
    private let expenseService = ExpenseService()

    var currentMonth: String { DateHelpers.currentMonthKey() }

    // MARK: - Budget Steps

    enum BudgetStep: Int, CaseIterable {
        case overall = 1
        case categories = 2
    }

    // MARK: - Computed Properties

    var hasBudget: Bool { budget != nil }

    var overallBudget: Double { budget?.overall ?? 0 }

    var totalSpent: Double { summary?.totalSpent ?? 0 }

    var budgetRemaining: Double { overallBudget - totalSpent }

    var isOverBudget: Bool { budgetRemaining < 0 }

    var overallProgress: Double {
        guard overallBudget > 0 else { return 0 }
        return min(totalSpent / overallBudget, 1.0)
    }

    // Per-category budget status
    var categoryBudgets: [CategoryBudgetStatus] {
        guard let budget else { return [] }

        return Constants.expenseCategories.compactMap { category in
            let budgeted = budget.categories[category.id] ?? 0
            let spent = summary?.categoryTotals[category.id] ?? 0
            guard budgeted > 0 || spent > 0 else { return nil }

            return CategoryBudgetStatus(
                category: category,
                budgeted: budgeted,
                spent: spent
            )
        }.sorted { $0.spent > $1.spent }
    }

    // Unbudgeted categories with spending
    var unbudgetedSpending: [CategoryBudgetStatus] {
        guard let budget else { return [] }
        return Constants.expenseCategories.compactMap { category in
            let budgeted = budget.categories[category.id] ?? 0
            let spent = summary?.categoryTotals[category.id] ?? 0
            guard budgeted == 0 && spent > 0 else { return nil }
            return CategoryBudgetStatus(category: category, budgeted: 0, spent: spent)
        }
    }

    // MARK: - Load Data

    func loadData(userId: String) async {
        isLoading = true
        do {
            async let budgetTask = budgetService.getBudget(userId: userId, month: currentMonth)
            async let summaryTask = expenseService.getMonthlySummary(userId: userId, month: currentMonth)

            let (budget, summary) = try await (budgetTask, summaryTask)
            self.budget = budget
            self.summary = summary
        } catch {
            print("Error loading budgets: \(error)")
        }
        isLoading = false
    }

    // MARK: - Save Budget

    func saveBudget(userId: String, overall: Double, categories: [String: Double], currency: String?) async throws {
        let budget = Budget(
            month: currentMonth,
            overall: overall,
            categories: categories,
            currency: currency
        )
        try await budgetService.setBudget(userId: userId, budget: budget)
        self.budget = budget
    }

    // MARK: - Delete Budget

    func deleteBudget(userId: String) async throws {
        try await budgetService.deleteBudget(userId: userId, month: currentMonth)
        budget = nil
    }

    func refresh(userId: String) async {
        await loadData(userId: userId)
    }
}

// MARK: - Category Budget Status

struct CategoryBudgetStatus: Identifiable {
    let category: ExpenseCategory
    let budgeted: Double
    let spent: Double

    var id: String { category.id }
    var remaining: Double { budgeted - spent }
    var isOverBudget: Bool { spent > budgeted && budgeted > 0 }
    var progress: Double {
        guard budgeted > 0 else { return 0 }
        return min(spent / budgeted, 1.0)
    }
}
