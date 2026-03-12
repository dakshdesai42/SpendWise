import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
struct ExpensesFeatureViewModelTests {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @Test
    func loadBuildsSummaryFiltersAndUpcomingBills() async {
        let expensesService = InMemoryExpensesService(
            monthData: [
                "2026-03": [
                    Expense(
                        id: "e1",
                        userId: "u1",
                        note: "Rent",
                        category: "rent",
                        amount: Decimal(string: "950")!,
                        amountHome: Decimal(string: "79000"),
                        currency: "USD",
                        date: makeDate(2026, 3, 2),
                        month: "2026-03",
                        type: .expense,
                        isRecurring: true,
                        recurringId: "r1"
                    ),
                    Expense(
                        id: "e2",
                        userId: "u1",
                        note: "Paycheck",
                        category: "salary",
                        amount: Decimal(string: "1200")!,
                        currency: "USD",
                        date: makeDate(2026, 3, 1),
                        month: "2026-03",
                        type: .income
                    )
                ]
            ]
        )

        let recurringService = InMemoryRecurringService(
            rules: [
                RecurringRule(
                    id: "r1",
                    userId: "u1",
                    note: "Rent",
                    amount: Decimal(string: "950")!,
                    category: "rent",
                    currency: "USD",
                    frequency: .monthly,
                    startDate: makeDate(2026, 1, 2)
                )
            ],
            skippedKeys: ["r1:2026-03-02"]
        )

        let viewModel = ExpensesFeatureViewModel(
            month: "2026-03",
            expensesService: expensesService,
            recurringService: recurringService,
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar),
            calendar: calendar
        )

        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 3, 1))

        #expect(viewModel.summary.totalSpent == Decimal(string: "950")!)
        #expect(viewModel.summary.transactionCount == 1)
        #expect(viewModel.filteredExpenses.count == 2)
        #expect(viewModel.upcomingBills.isEmpty)

        viewModel.filter = .recurring
        #expect(viewModel.filteredExpenses.count == 1)
        #expect(viewModel.filteredExpenses.first?.id == "e1")
    }

    @Test
    func addUpdateDeleteExpenseMutationsRecomputeState() async {
        let expensesService = InMemoryExpensesService(monthData: ["2026-03": []])
        let recurringService = InMemoryRecurringService(rules: [], skippedKeys: [])

        let viewModel = ExpensesFeatureViewModel(
            month: "2026-03",
            expensesService: expensesService,
            recurringService: recurringService,
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar),
            calendar: calendar
        )

        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 3, 1))
        #expect(viewModel.filteredExpenses.isEmpty)

        let added = await viewModel.addExpense(
            userId: "u1",
            draft: ExpenseDraft(
                amount: Decimal(string: "12.50")!,
                category: "food",
                note: "Lunch",
                date: makeDate(2026, 3, 11),
                currency: "USD",
                type: .expense
            )
        )

        #expect(added)
        #expect(viewModel.summary.totalSpent == Decimal(string: "12.50")!)
        #expect(viewModel.filteredExpenses.count == 1)

        guard let expenseId = viewModel.filteredExpenses.first?.id else {
            Issue.record("Expected an expense after add.")
            return
        }

        let updated = await viewModel.updateExpense(
            userId: "u1",
            expenseId: expenseId,
            patch: ExpensePatch(
                amount: Decimal(string: "15.00")!,
                note: "Lunch + tip"
            )
        )

        #expect(updated)
        #expect(viewModel.summary.totalSpent == Decimal(string: "15.00")!)
        #expect(viewModel.filteredExpenses.first?.note == "Lunch + tip")

        let deleted = await viewModel.deleteExpense(userId: "u1", expenseId: expenseId)
        #expect(deleted)
        #expect(viewModel.filteredExpenses.isEmpty)
        #expect(viewModel.summary.transactionCount == 0)
    }

    @Test
    func searchAndAmountFiltersUseMerchantCleanup() async {
        let expensesService = InMemoryExpensesService(
            monthData: [
                "2026-03": [
                    Expense(
                        id: "e1",
                        userId: "u1",
                        note: "POS DEBIT UBER *TRIP HELP.UBER.COM 4582",
                        category: "transport",
                        amount: Decimal(string: "18.75")!,
                        currency: "USD",
                        date: makeDate(2026, 3, 5),
                        month: "2026-03",
                        type: .expense
                    ),
                    Expense(
                        id: "e2",
                        userId: "u1",
                        note: "DoorDash",
                        category: "food",
                        amount: Decimal(string: "32.40")!,
                        currency: "USD",
                        date: makeDate(2026, 3, 6),
                        month: "2026-03",
                        type: .expense
                    )
                ]
            ]
        )

        let recurringService = InMemoryRecurringService(rules: [], skippedKeys: [])

        let viewModel = ExpensesFeatureViewModel(
            month: "2026-03",
            expensesService: expensesService,
            recurringService: recurringService,
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar),
            calendar: calendar
        )

        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 3, 1))

        viewModel.searchQuery = "uber"
        #expect(viewModel.filteredExpenses.count == 1)
        #expect(viewModel.filteredExpenses.first?.cleanedMerchantName == "Uber")

        viewModel.minimumAmountText = "20"
        #expect(viewModel.filteredExpenses.isEmpty)

        viewModel.searchQuery = "march food"
        viewModel.minimumAmountText = "30"
        #expect(viewModel.filteredExpenses.count == 1)
        #expect(viewModel.filteredExpenses.first?.id == "e2")
    }

    @Test
    func monthNavigationHandlesYearBoundaries() {
        let expensesService = InMemoryExpensesService(monthData: [:])
        let recurringService = InMemoryRecurringService(rules: [], skippedKeys: [])

        let viewModel = ExpensesFeatureViewModel(
            month: "2026-01",
            expensesService: expensesService,
            recurringService: recurringService,
            calendar: calendar
        )

        viewModel.moveToPreviousMonth()
        #expect(viewModel.month == "2025-12")

        viewModel.moveToNextMonth()
        viewModel.moveToNextMonth()
        #expect(viewModel.month == "2026-02")
    }
}

private actor ExpensesStore {
    private var monthData: [String: [Expense]]

    init(monthData: [String: [Expense]]) {
        self.monthData = monthData
    }

    func load(month: String) -> [Expense] {
        monthData[month, default: []]
    }

    func add(_ expense: Expense) {
        let key = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date)
        var current = monthData[key, default: []]
        current.append(expense)
        monthData[key] = current
    }

    func update(_ expense: Expense) {
        remove(id: expense.id)
        add(expense)
    }

    func delete(id: String, month: String) {
        var current = monthData[month, default: []]
        current.removeAll { $0.id == id }
        monthData[month] = current
    }

    private func remove(id: String) {
        for key in monthData.keys {
            var items = monthData[key] ?? []
            let originalCount = items.count
            items.removeAll { $0.id == id }
            if items.count != originalCount {
                monthData[key] = items
            }
        }
    }
}

private final class InMemoryExpensesService: ExpensesService {
    private let store: ExpensesStore

    init(monthData: [String: [Expense]]) {
        self.store = ExpensesStore(monthData: monthData)
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        await store.load(month: month).filter { $0.userId == userId }
    }

    func addExpense(_ expense: Expense) async throws {
        await store.add(expense)
    }

    func updateExpense(_ expense: Expense) async throws {
        await store.update(expense)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        _ = userId
        await store.delete(id: expenseId, month: month)
    }
}

private struct InMemoryRecurringService: RecurringService, RecurringSkipService {
    var rules: [RecurringRule]
    var skippedKeys: Set<String>

    func recurringRules(userId: String) async throws -> [RecurringRule] {
        rules.filter { $0.userId == userId }
    }

    func autoPost(userId: String, month: String) async throws {
        _ = userId
        _ = month
    }

    func deleteRecurringRule(userId: String, ruleId: String) async throws {
        _ = userId
        _ = ruleId
    }

    func skippedOccurrenceKeys(userId: String, from startDate: Date, daysAhead: Int) async throws -> Set<String> {
        _ = userId
        _ = startDate
        _ = daysAhead
        return skippedKeys
    }
}
