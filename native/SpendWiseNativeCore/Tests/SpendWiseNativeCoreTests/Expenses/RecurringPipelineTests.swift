import Testing
import Foundation
@testable import SpendWiseNativeCore

// The expense↔recurring pipeline: an expense that spawns a recurring rule
// must CLAIM the occurrence it covers (occurrence key), and lose that claim
// when detached — otherwise auto-post doubles the entry.
@MainActor
@Suite("Recurring pipeline")
struct RecurringPipelineTests {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func netflix(recurringId: String?, occurrenceKey: String?) -> Expense {
        Expense(
            id: "e1",
            userId: "u1",
            note: "Netflix",
            category: "entertainment",
            amount: 199,
            currency: "INR",
            date: makeDate(2026, 7, 8),
            month: "2026-07",
            type: .expense,
            isRecurring: recurringId != nil,
            recurringId: recurringId,
            recurringOccurrenceKey: occurrenceKey
        )
    }

    private func makeViewModel(
        expense: Expense,
        rules: [RecurringRule] = [],
        skippedKeys: Set<String> = []
    ) -> ExpensesFeatureViewModel {
        var recurring = RecurringServiceWithSkipsStub(
            recurringRulesHandler: { _ in rules }
        )
        recurring.skippedKeysHandler = { _, _, _ in skippedKeys }
        return ExpensesFeatureViewModel(
            month: "2026-07",
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in [expense] }),
            recurringService: recurring,
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar),
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))
    }

    private func rule(id: String, startDay: Int) -> RecurringRule {
        RecurringRule(
            id: id,
            userId: "u1",
            note: "Netflix",
            amount: 199,
            category: "entertainment",
            currency: "INR",
            frequency: .monthly,
            startDate: makeDate(2026, 7, startDay)
        )
    }

    @Test("Attaching a rule stamps the occurrence key onto the expense")
    func attachSetsOccurrenceKey() async {
        let viewModel = makeViewModel(expense: netflix(recurringId: nil, occurrenceKey: nil))
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 7, 8))

        let saved = await viewModel.updateExpense(
            userId: "u1",
            expenseId: "e1",
            patch: ExpensePatch(
                isRecurring: true,
                recurringId: "r1",
                recurringOccurrenceKey: "r1:2026-07-08"
            )
        )

        #expect(saved)
        let updated = viewModel.expenses.first { $0.id == "e1" }
        #expect(updated?.recurringId == "r1")
        #expect(updated?.recurringOccurrenceKey == "r1:2026-07-08")
    }

    @Test("Detaching clears both the link and the occurrence claim")
    func detachClearsOccurrenceKey() async {
        let viewModel = makeViewModel(
            expense: netflix(recurringId: "r1", occurrenceKey: "r1:2026-07-08")
        )
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 7, 8))

        let saved = await viewModel.updateExpense(
            userId: "u1",
            expenseId: "e1",
            patch: ExpensePatch(isRecurring: false)
        )

        #expect(saved)
        let updated = viewModel.expenses.first { $0.id == "e1" }
        #expect(updated?.isRecurring == false)
        #expect(updated?.recurringId == nil)
        #expect(updated?.recurringOccurrenceKey == nil)
    }

    @Test("applyRecurringRules refreshes rules and hides covered occurrences")
    func applyRulesRefreshesUpcomingBills() async {
        let viewModel = makeViewModel(
            expense: netflix(recurringId: nil, occurrenceKey: nil),
            rules: [],
            // The just-logged expense covers today's occurrence — the host
            // records this as a "paid" skip the moment the rule is created.
            skippedKeys: ["r1:2026-07-08"]
        )
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 7, 8))
        #expect(viewModel.recurringRules.isEmpty)

        await viewModel.applyRecurringRules(
            userId: "u1",
            rules: [rule(id: "r1", startDay: 8)],
            referenceDate: makeDate(2026, 7, 8),
            daysAhead: 45
        )

        #expect(viewModel.recurringRules.count == 1)
        // Today's occurrence is covered by the logged expense; the next one
        // (Aug 8) is the first real upcoming bill.
        #expect(viewModel.upcomingBills.count == 1)
        #expect(viewModel.upcomingBills.first?.dueDate == makeDate(2026, 8, 8))
    }

    @Test("Calculator surfaces the start-date occurrence when nothing covers it")
    func uncoveredStartDateIsDue() {
        let bills = UpcomingBillsCalculator(calendar: calendar).calculate(
            rules: [rule(id: "r1", startDay: 8)],
            from: makeDate(2026, 7, 8),
            daysAhead: 10
        )
        #expect(bills.first?.dueDate == makeDate(2026, 7, 8))
    }
}
