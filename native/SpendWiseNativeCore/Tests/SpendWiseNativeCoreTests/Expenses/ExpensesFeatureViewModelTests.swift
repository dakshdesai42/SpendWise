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
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))

        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 3, 1))

        // totalSpent uses expense.amount directly — single-currency, no conversion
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
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))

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
    func movingExpenseToAnotherMonthReportsBothSidesOfTheMove() async {
        let original = Expense(
            id: "e1",
            userId: "u1",
            note: "Hotel",
            category: "travel",
            amount: 120,
            currency: "GBP",
            date: makeDate(2026, 3, 31),
            month: "2026-03",
            type: .expense
        )
        let expensesService = PreviousMonthTrackingExpensesService(
            monthData: ["2026-03": [original]]
        )
        let viewModel = ExpensesFeatureViewModel(
            month: "2026-03",
            expensesService: expensesService,
            recurringService: InMemoryRecurringService(rules: [], skippedKeys: []),
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar),
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))

        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 3, 1))
        let updated = await viewModel.updateExpense(
            userId: "u1",
            expenseId: "e1",
            patch: ExpensePatch(date: makeDate(2026, 4, 1))
        )

        #expect(updated)
        let call = await expensesService.lastUpdate
        #expect(call?.currentMonth == "2026-04")
        #expect(call?.previousMonth == "2026-03")
    }

    @Test
    func conflictingEditIsRejectedAndRestoresTheServerVersion() async {
        let original = Expense(
            id: "e1",
            userId: "u1",
            note: "Original",
            category: "food",
            amount: 20,
            currency: "GBP",
            date: makeDate(2026, 3, 10),
            month: "2026-03",
            type: .expense,
            revision: 3
        )
        let service = ConflictingExpensesService(expense: original, currentRevision: 4)
        let viewModel = ExpensesFeatureViewModel(
            month: "2026-03",
            expensesService: service,
            recurringService: InMemoryRecurringService(rules: [], skippedKeys: []),
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))

        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 3, 1))
        let updated = await viewModel.updateExpense(
            userId: "u1",
            expenseId: "e1",
            patch: ExpensePatch(note: "My stale edit")
        )

        #expect(!updated)
        #expect(viewModel.expenses.first?.note == "Original")
        #expect(viewModel.expenses.first?.revision == 3)
        #expect(viewModel.errorMessage?.contains("another device") == true)
        let attemptedRevision = await service.attemptedRevision
        #expect(attemptedRevision == 4)
    }

    @Test
    func addAndUpdateCleanKnownMerchantNames() async {
        let expensesService = InMemoryExpensesService(monthData: ["2026-03": []])
        let recurringService = InMemoryRecurringService(rules: [], skippedKeys: [])

        let viewModel = ExpensesFeatureViewModel(
            month: "2026-03",
            expensesService: expensesService,
            recurringService: recurringService,
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar),
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))

        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 3, 1))

        let added = await viewModel.addExpense(
            userId: "u1",
            draft: ExpenseDraft(
                amount: Decimal(string: "6.50")!,
                category: "food",
                note: "Coffee",
                merchant: "starbuck",
                date: makeDate(2026, 3, 11),
                currency: "USD",
                type: .expense
            )
        )

        #expect(added)
        #expect(viewModel.filteredExpenses.first?.merchant == "Starbucks")
        #expect(viewModel.filteredExpenses.first?.merchantId == "brand:starbucks.com")
        #expect(viewModel.filteredExpenses.first?.merchantDomain == "starbucks.com")
        #expect(viewModel.filteredExpenses.first?.merchantNormalizedKey == "starbucks")
        #expect(viewModel.filteredExpenses.first?.merchantIdentitySource == MerchantIdentity.Source.catalogBrand.rawValue)

        guard let expenseId = viewModel.filteredExpenses.first?.id else {
            Issue.record("Expected an expense after add.")
            return
        }

        let updated = await viewModel.updateExpense(
            userId: "u1",
            expenseId: expenseId,
            patch: ExpensePatch(merchant: "mcd")
        )

        #expect(updated)
        #expect(viewModel.filteredExpenses.first?.merchant == "McDonald's")
        #expect(viewModel.filteredExpenses.first?.merchantId == "brand:mcdonalds.com")
        #expect(viewModel.filteredExpenses.first?.merchantDomain == "mcdonalds.com")
        #expect(viewModel.filteredExpenses.first?.merchantNormalizedKey == "mcdonald s")
        #expect(viewModel.filteredExpenses.first?.merchantIdentitySource == MerchantIdentity.Source.catalogBrand.rawValue)
    }

    @Test
    func optimisticExpenseMutationsApplyBeforeBackendCompletes() async {
        let expensesService = BlockingExpensesService(monthData: ["2026-03": []])
        let recurringService = InMemoryRecurringService(rules: [], skippedKeys: [])

        let viewModel = ExpensesFeatureViewModel(
            month: "2026-03",
            expensesService: expensesService,
            recurringService: recurringService,
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar),
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))

        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 3, 1))

        let addTask = Task {
            await viewModel.addExpense(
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
        }

        await expensesService.waitForAdd()
        #expect(viewModel.filteredExpenses.count == 1)
        #expect(viewModel.summary.totalSpent == Decimal(string: "12.50")!)

        #expect(await addTask.value)

        guard let addedExpense = viewModel.filteredExpenses.first else {
            Issue.record("Expected the optimistic add to remain after backend success.")
            return
        }

        let updateTask = Task {
            await viewModel.updateExpense(
                userId: "u1",
                expenseId: addedExpense.id,
                patch: ExpensePatch(
                    amount: Decimal(string: "15.00")!,
                    note: "Lunch + tip"
                )
            )
        }

        await expensesService.waitForUpdate()
        #expect(viewModel.filteredExpenses.first?.note == "Lunch + tip")
        #expect(viewModel.summary.totalSpent == Decimal(string: "15.00")!)

        #expect(await updateTask.value)

        let deleteTask = Task {
            await viewModel.deleteExpense(userId: "u1", expenseId: addedExpense.id)
        }

        await expensesService.waitForDelete()
        #expect(viewModel.filteredExpenses.isEmpty)
        #expect(viewModel.summary.transactionCount == 0)

        #expect(await deleteTask.value)
    }

    @Test
    func nonOfflineFailureRollsBackOptimisticMutation() async {
        let error = TestFailureError()
        let expensesService = ThrowingExpensesService(
            monthData: [
                "2026-03": [
                    Expense(
                        id: "e1",
                        userId: "u1",
                        note: "Rent",
                        category: "housing",
                        amount: Decimal(string: "950")!,
                        currency: "USD",
                        date: makeDate(2026, 3, 2),
                        month: "2026-03",
                        type: .expense
                    )
                ]
            ],
            error: error
        )
        let recurringService = InMemoryRecurringService(rules: [], skippedKeys: [])

        let viewModel = ExpensesFeatureViewModel(
            month: "2026-03",
            expensesService: expensesService,
            recurringService: recurringService,
            upcomingBillsCalculator: UpcomingBillsCalculator(calendar: calendar),
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))

        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 3, 1))
        #expect(viewModel.filteredExpenses.count == 1)

        let failedUpdate = await viewModel.updateExpense(
            userId: "u1",
            expenseId: "e1",
            patch: ExpensePatch(
                amount: Decimal(string: "975")!,
                note: "Updated rent"
            )
        )

        #expect(!failedUpdate)
        #expect(viewModel.filteredExpenses.count == 1)
        #expect(viewModel.filteredExpenses.first?.note == "Rent")
        #expect(viewModel.summary.totalSpent == Decimal(string: "950")!)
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
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))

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
            calendar: calendar,
            offlineQueue: OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))

        viewModel.moveToPreviousMonth()
        #expect(viewModel.month == "2025-12")

        viewModel.moveToNextMonth()
        viewModel.moveToNextMonth()
        #expect(viewModel.month == "2026-02")
    }

    @Test
    func offlineMutationsAreQueuedAndSyncedOnReconnect() async {
        let storageKey = "test.offline.queue.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: "SpendWiseNativeCoreTests")!
        defaults.removeObject(forKey: storageKey)
        let offlineQueue = OfflineExpenseMutationQueue(userDefaults: defaults, storageKey: storageKey)

        let service = FlakyExpensesService(monthData: ["2026-03": []], isOffline: true)
        let recurringService = InMemoryRecurringService(rules: [], skippedKeys: [])
        let viewModel = ExpensesFeatureViewModel(
            month: "2026-03",
            expensesService: service,
            recurringService: recurringService,
            calendar: calendar,
            offlineQueue: offlineQueue)

        let addedOffline = await viewModel.addExpense(
            userId: "u1",
            draft: ExpenseDraft(
                amount: Decimal(string: "19.50")!,
                category: "food",
                note: "Offline coffee",
                date: makeDate(2026, 3, 10),
                currency: "USD",
                type: .expense
            )
        )

        #expect(addedOffline)
        #expect(viewModel.pendingOfflineMutations == 1)
        #expect(viewModel.filteredExpenses.count == 1)

        await service.setOffline(false)
        await viewModel.load(userId: "u1", referenceDate: makeDate(2026, 3, 10))

        #expect(viewModel.pendingOfflineMutations == 0)
        #expect(viewModel.filteredExpenses.count == 1)
        #expect(viewModel.summary.totalSpent == Decimal(string: "19.50")!)
    }
}

private actor ConflictingExpensesService: ExpensesService {
    private let expense: Expense
    private let currentRevision: Int
    private(set) var attemptedRevision: Int?

    init(expense: Expense, currentRevision: Int) {
        self.expense = expense
        self.currentRevision = currentRevision
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        expense.month == month ? [expense] : []
    }

    func addExpense(_ expense: Expense) async throws {}

    func updateExpense(_ expense: Expense) async throws {
        attemptedRevision = expense.revision
        throw ExpenseEditConflictError(
            expectedRevision: max(0, expense.resolvedRevision - 1),
            currentRevision: currentRevision
        )
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {}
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

private actor PreviousMonthTrackingExpensesService: ExpensesService {
    struct UpdateCall: Sendable {
        let currentMonth: String?
        let previousMonth: String?
    }

    private let store: ExpensesStore
    private(set) var lastUpdate: UpdateCall?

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
        try await updateExpense(expense, previousMonth: nil)
    }

    func updateExpense(_ expense: Expense, previousMonth: String?) async throws {
        lastUpdate = UpdateCall(currentMonth: expense.month, previousMonth: previousMonth)
        await store.update(expense)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        await store.delete(id: expenseId, month: month)
    }
}

private final class FlakyExpensesService: ExpensesService {
    private let store: ExpensesStore
    private let offlineState: LockedBool

    init(monthData: [String: [Expense]], isOffline: Bool) {
        self.store = ExpensesStore(monthData: monthData)
        self.offlineState = LockedBool(initialValue: isOffline)
    }

    func setOffline(_ isOffline: Bool) async {
        await offlineState.set(isOffline)
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        if await offlineState.value {
            throw URLError(.notConnectedToInternet)
        }
        return await store.load(month: month).filter { $0.userId == userId }
    }

    func addExpense(_ expense: Expense) async throws {
        if await offlineState.value {
            throw URLError(.notConnectedToInternet)
        }
        await store.add(expense)
    }

    func updateExpense(_ expense: Expense) async throws {
        if await offlineState.value {
            throw URLError(.notConnectedToInternet)
        }
        await store.update(expense)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        _ = userId
        if await offlineState.value {
            throw URLError(.notConnectedToInternet)
        }
        await store.delete(id: expenseId, month: month)
    }
}

private final class BlockingExpensesService: ExpensesService {
    private let store: ExpensesStore
    private let blocker = OperationBlocker()

    init(monthData: [String: [Expense]]) {
        self.store = ExpensesStore(monthData: monthData)
    }

    func waitForAdd() async {
        await blocker.waitForStart(.add)
    }

    func waitForUpdate() async {
        await blocker.waitForStart(.update)
    }

    func waitForDelete() async {
        await blocker.waitForStart(.delete)
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        await store.load(month: month).filter { $0.userId == userId }
    }

    func addExpense(_ expense: Expense) async throws {
        await blocker.block(.add)
        await store.add(expense)
    }

    func updateExpense(_ expense: Expense) async throws {
        await blocker.block(.update)
        await store.update(expense)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        _ = userId
        await blocker.block(.delete)
        await store.delete(id: expenseId, month: month)
    }
}

private final class ThrowingExpensesService: ExpensesService {
    private let store: ExpensesStore
    private let error: Error

    init(monthData: [String: [Expense]], error: Error) {
        self.store = ExpensesStore(monthData: monthData)
        self.error = error
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        await store.load(month: month).filter { $0.userId == userId }
    }

    func addExpense(_ expense: Expense) async throws {
        _ = expense
        throw error
    }

    func updateExpense(_ expense: Expense) async throws {
        _ = expense
        throw error
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        _ = userId
        _ = expenseId
        _ = month
        throw error
    }
}

private struct TestFailureError: Error, LocalizedError {
    var errorDescription: String? { "Expected test failure" }
}

private actor OperationBlocker {
    enum Operation {
        case add
        case update
        case delete
    }

    private var started: Set<Operation> = []
    private var releaseRequested: Set<Operation> = []
    private var startWaiters: [Operation: [CheckedContinuation<Void, Never>]] = [:]
    private var releaseWaiters: [Operation: [CheckedContinuation<Void, Never>]] = [:]

    func block(_ operation: Operation) async {
        started.insert(operation)
        let startedContinuations = startWaiters.removeValue(forKey: operation) ?? []
        for continuation in startedContinuations {
            continuation.resume()
        }

        if releaseRequested.contains(operation) {
            releaseRequested.remove(operation)
            return
        }

        await withCheckedContinuation { continuation in
            releaseWaiters[operation, default: []].append(continuation)
        }
    }

    func waitForStart(_ operation: Operation) async {
        if !started.contains(operation) {
            await withCheckedContinuation { continuation in
                startWaiters[operation, default: []].append(continuation)
            }
        }

        if var continuations = releaseWaiters[operation], !continuations.isEmpty {
            let continuation = continuations.removeFirst()
            releaseWaiters[operation] = continuations
            continuation.resume()
        } else {
            releaseRequested.insert(operation)
        }
    }
}

private actor LockedBool {
    private var rawValue: Bool

    init(initialValue: Bool) {
        self.rawValue = initialValue
    }

    var value: Bool {
        rawValue
    }

    func set(_ nextValue: Bool) {
        rawValue = nextValue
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

    func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal? = nil) async throws {
        _ = userId
        _ = bill
    }

    func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws {
        _ = userId
        _ = recurringRuleId
        _ = dueDate
    }

    func deleteRecurringRule(userId: String, ruleId: String) async throws {
        _ = userId
        _ = ruleId
    }

    func createRecurringRule(userId: String, rule: RecurringRule) async throws {}
    func updateRecurringRule(userId: String, rule: RecurringRule) async throws {}
    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws {}

    func skippedOccurrenceKeys(userId: String, from startDate: Date, daysAhead: Int) async throws -> Set<String> {
        _ = userId
        _ = startDate
        _ = daysAhead
        return skippedKeys
    }
}
