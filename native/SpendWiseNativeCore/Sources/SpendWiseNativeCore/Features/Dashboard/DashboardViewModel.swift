import Foundation
import Observation

public struct MonthlyTrendPoint: Identifiable, Equatable {
    public var id: String { month }
    public let month: String
    public let label: String
    public let spending: Decimal
    public let income: Decimal

    public init(month: String, label: String, spending: Decimal, income: Decimal) {
        self.month = month
        self.label = label
        self.spending = spending
        self.income = income
    }
}

@MainActor
@Observable
public final class DashboardViewModel {
    public private(set) var totalSpent: Decimal = 0
    public private(set) var transactionCount: Int = 0
    public private(set) var upcomingBills: [UpcomingBill] = []
    public private(set) var upcomingBillsTotal: Decimal = 0
    public private(set) var monthlyBudget: Decimal?
    public private(set) var budgetInsights: BudgetInsights?
    public private(set) var categoryBreakdown: [(category: String, amount: Decimal)] = []
    public private(set) var recentExpenses: [Expense] = []
    public private(set) var monthlyTrends: [MonthlyTrendPoint] = []

    public var budgetProgress: Double {
        guard let budget = monthlyBudget, budget > 0 else { return 0 }
        return NSDecimalNumber(decimal: totalSpent).doubleValue / NSDecimalNumber(decimal: budget).doubleValue
    }

    public var budgetStatusLabel: String {
        let p = budgetProgress
        if p < 0.7 { return "On Track" }
        if p < 0.9 { return "Watch It" }
        if p < 1.0 { return "Almost There" }
        return "Over Budget"
    }

    private let expensesService: ExpensesService
    private let recurringService: RecurringService
    private let budgetService: BudgetService?
    private let upcomingBillsCalculator: UpcomingBillsCalculator
    private let referenceDateProvider: () -> Date

    public init(
        expensesService: ExpensesService,
        recurringService: RecurringService,
        budgetService: BudgetService? = nil,
        upcomingBillsCalculator: UpcomingBillsCalculator = UpcomingBillsCalculator(),
        referenceDateProvider: @escaping () -> Date = Date.init
    ) {
        self.expensesService = expensesService
        self.recurringService = recurringService
        self.budgetService = budgetService
        self.upcomingBillsCalculator = upcomingBillsCalculator
        self.referenceDateProvider = referenceDateProvider
    }

    public func load(
        userId: String,
        month: String,
        referenceDate: Date = Date()
    ) async throws {
        try await recurringService.autoPost(userId: userId, month: month)
        async let loadedExpenses = expensesService.expenses(userId: userId, month: month)
        async let loadedRules = recurringService.recurringRules(userId: userId)
        async let loadedSkippedKeys = loadSkippedOccurrenceKeys(
            userId: userId,
            from: referenceDate,
            daysAhead: 30
        )
        async let loadedBudget = loadBudget(userId: userId, month: month)

        let expenses = try await loadedExpenses
        let recurringRules = try await loadedRules
        let skippedKeys = try await loadedSkippedKeys
        monthlyBudget = try await loadedBudget

        let summary = ExpenseSummaryCalculator.summarize(expenses)
        totalSpent = summary.totalSpent
        transactionCount = summary.transactionCount
        budgetInsights = BudgetInsightsCalculator.calculate(
            month: month,
            budget: monthlyBudget,
            spent: summary.totalSpent,
            referenceDate: referenceDateProvider(),
            calendar: Calendar.current
        )

        categoryBreakdown = summary.categoryTotals
            .map { (category: $0.key, amount: $0.value) }
            .sorted { $0.amount > $1.amount }

        recentExpenses = Array(
            expenses
                .filter { $0.type == .expense }
                .sorted { $0.date > $1.date }
                .prefix(5)
        )

        upcomingBills = upcomingBillsCalculator.calculate(
            rules: recurringRules,
            from: referenceDate,
            daysAhead: 30,
            skippedOccurrenceKeys: skippedKeys
        )
        upcomingBillsTotal = upcomingBills.reduce(Decimal.zero) { partial, item in
            partial + item.amount
        }

        // Load trend data for past 6 months (including current)
        await loadTrends(userId: userId, currentMonth: month)
    }

    private func loadTrends(userId: String, currentMonth: String) async {
        let calendar = Calendar.current
        var months: [String] = []
        var cursor = currentMonth

        for _ in 0..<6 {
            months.insert(cursor, at: 0)
            cursor = MonthKeyNavigator.previousMonth(from: cursor, calendar: calendar) ?? cursor
        }

        let shortFormatter = DateFormatter()
        shortFormatter.dateFormat = "MMM"

        var points: [MonthlyTrendPoint] = []
        for m in months {
            let expenses = (try? await expensesService.expenses(userId: userId, month: m)) ?? []
            let spending = expenses.filter { $0.type == .expense }.reduce(Decimal.zero) { $0 + $1.amount }
            let income = expenses.filter { $0.type == .income }.reduce(Decimal.zero) { $0 + $1.amount }
            let label: String
            if let date = MonthKeyNavigator.date(from: m, calendar: calendar) {
                label = shortFormatter.string(from: date)
            } else {
                label = m
            }
            points.append(MonthlyTrendPoint(month: m, label: label, spending: spending, income: income))
        }
        monthlyTrends = points
    }

    private func loadSkippedOccurrenceKeys(
        userId: String,
        from referenceDate: Date,
        daysAhead: Int
    ) async throws -> Set<String> {
        guard let skipService = recurringService as? RecurringSkipService else { return [] }
        return try await skipService.skippedOccurrenceKeys(
            userId: userId,
            from: referenceDate,
            daysAhead: daysAhead
        )
    }

    private func loadBudget(userId: String, month: String) async throws -> Decimal? {
        guard let service = budgetService else { return nil }
        return try await service.monthlyBudget(userId: userId, month: month)
    }
}
