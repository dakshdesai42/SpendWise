import Foundation

@MainActor
final class DashboardViewModel: ObservableObject {
    @Published var recentExpenses: [Expense] = []
    @Published var summary: MonthlySummary?
    @Published var budget: Budget?
    @Published var goals: [Goal] = []
    @Published var weeklyReview: WeeklyReview?
    @Published var monthlyTrend: [(month: String, total: Double)] = []
    @Published var upcomingBills: [Expense] = []
    @Published var isLoading = true
    @Published var hasError = false
    @Published var errorMessage: String?

    private let expenseService = ExpenseService()
    private let budgetService = BudgetService()
    private let goalService = GoalService()
    private let recurringService = RecurringService()

    var currentMonth: String { DateHelpers.currentMonthKey() }

    var totalSpent: Double { summary?.totalSpent ?? 0 }
    var budgetRemaining: Double {
        guard let budget else { return 0 }
        return budget.overall - totalSpent
    }
    var budgetProgress: Double {
        guard let budget, budget.overall > 0 else { return 0 }
        return min(totalSpent / budget.overall, 1.0)
    }
    var isOverBudget: Bool { budgetRemaining < 0 }

    var loggedToday: Bool {
        recentExpenses.contains { DateHelpers.isToday($0.date) }
    }

    // MARK: - Load All Data

    func loadData(userId: String) async {
        isLoading = true
        hasError = false
        errorMessage = nil

        async let recentTask = expenseService.getRecentExpenses(userId: userId, count: 10)
        async let summaryTask = expenseService.getMonthlySummary(userId: userId, month: currentMonth)
        async let budgetTask = budgetService.getBudget(userId: userId, month: currentMonth)
        async let goalsTask = goalService.getGoals(userId: userId)
        async let upcomingTask = recurringService.getUpcomingBills(userId: userId, days: 30)

        do {
            let (recent, summary, budget, goals, upcoming) = try await (
                recentTask, summaryTask, budgetTask, goalsTask, upcomingTask
            )

            self.recentExpenses = recent.filter { $0.type != .income }
            self.summary = summary
            self.budget = budget
            self.goals = goals
            self.upcomingBills = upcoming

            // Build weekly review
            await loadWeeklyReview(userId: userId)

            // Build monthly trend
            await loadMonthlyTrend(userId: userId)

        } catch {
            hasError = true
            errorMessage = error.localizedDescription
        }

        isLoading = false
    }

    // MARK: - Weekly Review

    private func loadWeeklyReview(userId: String) async {
        let thisWeekStart = DateHelpers.startOfWeek()
        let prevWeekStart = DateHelpers.startOfPreviousWeek()

        do {
            async let thisWeek = expenseService.getExpensesInRange(
                userId: userId,
                start: thisWeekStart,
                end: Date()
            )
            async let prevWeek = expenseService.getExpensesInRange(
                userId: userId,
                start: prevWeekStart,
                end: thisWeekStart
            )

            let (tw, pw) = try await (thisWeek, prevWeek)
            weeklyReview = WeeklyReview.build(thisWeek: tw, previousWeek: pw)
        } catch {
            // Non-critical, just skip
        }
    }

    // MARK: - Monthly Trend

    private func loadMonthlyTrend(userId: String) async {
        let months = DateHelpers.previousMonthKeys(count: 6)
        do {
            let summaries = try await expenseService.getMultipleMonthSummaries(userId: userId, months: months)
            monthlyTrend = months.reversed().map { month in
                (month: month, total: summaries[month]?.totalSpent ?? 0)
            }
        } catch {
            // Non-critical
        }
    }

    // MARK: - Refresh

    func refresh(userId: String) async {
        await loadData(userId: userId)
    }
}
