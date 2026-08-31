import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Fixtures

/// An expenses service with a controllable live feed. `push` plays the role
/// of Firestore delivering a fresh snapshot of the whole month.
///
/// Not isolated to an actor: every test drives it from the main actor, and
/// keeping it unisolated means it satisfies `ExpensesService` exactly as the
/// real Firebase service does.
private final class LiveExpensesServiceStub: ExpensesService, @unchecked Sendable {
    private var stored: [String: [Expense]]
    private(set) var observerCount = 0
    private(set) var cancelCount = 0
    private(set) var observedMonths: [String] = []
    private var onUpdate: (([Expense]) -> Void)?
    private var onError: ((String) -> Void)?

    init(monthData: [String: [Expense]] = [:]) {
        self.stored = monthData
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        stored[month, default: []]
    }

    func addExpense(_ expense: Expense) async throws {
        let key = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date)
        stored[key, default: []].append(expense)
    }

    func updateExpense(_ expense: Expense) async throws {
        stored[expense.month ?? "", default: []].removeAll { $0.id == expense.id }
        try await addExpense(expense)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        stored[month, default: []].removeAll { $0.id == expenseId }
    }

    func observeExpenses(
        userId: String,
        month: String,
        onUpdate: @escaping ([Expense]) -> Void,
        onError: @escaping (String) -> Void
    ) -> LiveSubscription? {
        observerCount += 1
        observedMonths.append(month)
        self.onUpdate = onUpdate
        self.onError = onError
        return ClosureLiveSubscription { [weak self] in
            self?.cancelCount += 1
        }
    }

    /// Firestore delivering a snapshot: the complete current month.
    func push(_ expenses: [Expense]) {
        onUpdate?(expenses)
    }

    func failLiveFeed(_ message: String) {
        onError?(message)
    }
}

/// Implements only what `ExpensesService` requires — the shape of every
/// in-memory store, preview service and test stub that predates the live
/// feed. Used to prove the protocol default keeps them working.
private final class MinimalExpensesService: ExpensesService, @unchecked Sendable {
    func expenses(userId: String, month: String) async throws -> [Expense] { [] }
    func addExpense(_ expense: Expense) async throws {}
    func updateExpense(_ expense: Expense) async throws {}
    func deleteExpense(userId: String, expenseId: String, month: String) async throws {}
}

private final class NoRulesRecurringService: RecurringService, @unchecked Sendable {
    func recurringRules(userId: String) async throws -> [RecurringRule] { [] }
    func autoPost(userId: String, month: String) async throws {}
    func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal?) async throws {}
    func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws {}
    func deleteRecurringRule(userId: String, ruleId: String) async throws {}
    func createRecurringRule(userId: String, rule: RecurringRule) async throws {}
    func updateRecurringRule(userId: String, rule: RecurringRule) async throws {}
    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws {}
}

private func utcCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}

private func julyDate(_ day: Int) -> Date {
    utcCalendar().date(from: DateComponents(year: 2026, month: 7, day: day))!
}

private func makeExpense(_ id: String, amount: Decimal, day: Int = 10) -> Expense {
    Expense(
        id: id, userId: "u1", note: "note-\(id)",
        category: "food", amount: amount, currency: "USD",
        date: julyDate(day), month: "2026-07", type: .expense
    )
}

/// Lets the main-actor hop out of the listener callback run.
@MainActor
private func drainMainQueue() async {
    // Was six yields, which is enough in isolation and not enough under
    // full-suite concurrency — see `AsyncSettling.swift`. Prefer
    // `settle(until:)` where there is a predicate to wait on.
    await drainMainActor()
}

// MARK: - The opt-in contract

@Suite("Live expenses: the contract")
struct LiveExpensesProtocolTests {

    @Test("A service that never heard of the live feed still compiles and opts out")
    func defaultImplementationOptsOut() {
        let service = MinimalExpensesService()
        let subscription = service.observeExpenses(
            userId: "u1", month: "2026-07", onUpdate: { _ in }, onError: { _ in }
        )
        #expect(subscription == nil)
    }

    @Test("An empty user or month is refused rather than observed")
    @MainActor
    func rejectsEmptyIdentifiers() {
        let stub = LiveExpensesServiceStub()
        let viewModel = DashboardViewModel(
            expensesService: stub,
            recurringService: NoRulesRecurringService()
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())

        viewModel.startLiveUpdates(userId: "", month: "2026-07")
        viewModel.startLiveUpdates(userId: "u1", month: "")

        #expect(stub.observerCount == 0)
    }

    @Test("Cancelling a closure subscription runs its teardown exactly once")
    func closureSubscriptionCancelsOnce() {
        let counter = LockedCounter()
        let subscription = ClosureLiveSubscription { counter.increment() }

        subscription.cancel()
        subscription.cancel()

        #expect(counter.value == 1)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }
    func increment() {
        lock.lock(); count += 1; lock.unlock()
    }
}

// MARK: - The expenses screen

@Suite("Live expenses: the expenses screen")
@MainActor
struct LiveExpensesFeatureTests {

    private func makeViewModel(
        _ stub: LiveExpensesServiceStub,
        queue: OfflineExpenseMutationQueue? = nil
    ) -> ExpensesFeatureViewModel {
        ExpensesFeatureViewModel(
            month: "2026-07",
            expensesService: stub,
            recurringService: NoRulesRecurringService(),
            offlineQueue: queue ?? OfflineExpenseMutationQueue(
                userDefaults: .standard, storageKey: UUID().uuidString
            ))
    }

    @Test("A successful load subscribes to the month it loaded")
    func loadStartsTheFeed() async {
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": []])
        let viewModel = makeViewModel(stub)

        await viewModel.load(userId: "u1", referenceDate: julyDate(15))

        #expect(viewModel.isLive)
        #expect(stub.observedMonths == ["2026-07"])
    }

    @Test("A change made somewhere else shows up with no refresh")
    func serverPushLandsInTheList() async {
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": []])
        let viewModel = makeViewModel(stub)
        await viewModel.load(userId: "u1", referenceDate: julyDate(15))
        #expect(viewModel.expenses.isEmpty)

        // A Plaid import, or the same account on another device.
        stub.push([makeExpense("bank-import", amount: 42)])
        await settle { !viewModel.expenses.isEmpty }

        #expect(viewModel.expenses.map(\.id) == ["bank-import"])
        #expect(viewModel.summary.totalSpent == 42)
    }

    @Test("A deletion elsewhere removes the row here")
    func serverDeletionPropagates() async {
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": [makeExpense("e1", amount: 10)]])
        let viewModel = makeViewModel(stub)
        await viewModel.load(userId: "u1", referenceDate: julyDate(15))
        #expect(viewModel.expenses.count == 1)

        stub.push([])
        await settle { viewModel.expenses.isEmpty }

        #expect(viewModel.expenses.isEmpty)
    }

    /// The overlay that keeps offline mode safe: a snapshot that predates a
    /// parked local change must not erase it.
    @Test("A snapshot without a queued offline change does not erase it")
    func offlineMutationSurvivesASnapshot() async {
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": []])
        let queue = OfflineExpenseMutationQueue(userDefaults: .standard, storageKey: UUID().uuidString)
        await queue.enqueue(
            OfflineExpenseMutation(
                id: "m1", userId: "u1", month: "2026-07", type: .add,
                expense: makeExpense("parked", amount: 7)
            )
        )
        let viewModel = makeViewModel(stub, queue: queue)

        // Subscribe directly: this is about the merge, not about loading.
        viewModel.startLiveUpdates(userId: "u1", month: "2026-07")
        stub.push([makeExpense("server-side", amount: 3)])
        await drainMainQueue()

        #expect(Set(viewModel.expenses.map(\.id)) == ["server-side", "parked"])
    }

    @Test("Stopping tears the listener down and later snapshots are ignored")
    func stopCancels() async {
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": []])
        let viewModel = makeViewModel(stub)
        await viewModel.load(userId: "u1", referenceDate: julyDate(15))

        viewModel.stopLiveUpdates()
        #expect(!viewModel.isLive)
        #expect(stub.cancelCount == 1)

        stub.push([makeExpense("late", amount: 1)])
        await drainMainQueue()
        #expect(viewModel.expenses.isEmpty)
    }

    @Test("Re-subscribing to the month already observed does nothing")
    func startIsIdempotent() async {
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": []])
        let viewModel = makeViewModel(stub)

        await viewModel.load(userId: "u1", referenceDate: julyDate(15))
        viewModel.startLiveUpdates(userId: "u1", month: "2026-07")
        viewModel.startLiveUpdates(userId: "u1", month: "2026-07")

        #expect(stub.observerCount == 1)
        #expect(stub.cancelCount == 0)
    }

    @Test("Switching months moves the listener instead of stacking another")
    func switchingMonthsMovesTheFeed() async {
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": [], "2026-08": []])
        let viewModel = makeViewModel(stub)
        await viewModel.load(userId: "u1", referenceDate: julyDate(15))

        viewModel.startLiveUpdates(userId: "u1", month: "2026-08")

        #expect(stub.observedMonths == ["2026-07", "2026-08"])
        #expect(stub.cancelCount == 1)
    }

    @Test("A dropped feed is reported quietly, not as a failed screen")
    func liveErrorDoesNotBecomeAnErrorScreen() async {
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": []])
        let viewModel = makeViewModel(stub)
        await viewModel.load(userId: "u1", referenceDate: julyDate(15))

        stub.failLiveFeed("connection lost")
        await drainMainQueue()

        #expect(viewModel.liveErrorMessage == "connection lost")
        #expect(viewModel.errorMessage == nil)
    }
}

// MARK: - Home

@Suite("Live expenses: home")
@MainActor
struct LiveExpensesDashboardTests {

    private func makeViewModel(_ stub: LiveExpensesServiceStub) -> DashboardViewModel {
        DashboardViewModel(
            expensesService: stub,
            recurringService: NoRulesRecurringService(),
            referenceDateProvider: { julyDate(15) }
        , eventBus: AppEventBus(), snapshotStore: SnapshotStore.temporary())
    }

    @Test("Home recomputes its totals from a pushed snapshot")
    func pushUpdatesTotals() async throws {
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": [makeExpense("e1", amount: 20)]])
        let viewModel = makeViewModel(stub)
        try await viewModel.load(userId: "u1", month: "2026-07", referenceDate: julyDate(15))
        #expect(viewModel.totalSpent == 20)

        stub.push([makeExpense("e1", amount: 20), makeExpense("e2", amount: 5)])
        await drainMainQueue()

        #expect(viewModel.totalSpent == 25)
        #expect(viewModel.transactionCount == 2)
    }

    @Test("An identical snapshot does not churn derived state")
    func identicalSnapshotIsIgnored() async throws {
        let expenses = [makeExpense("e1", amount: 20)]
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": expenses])
        let viewModel = makeViewModel(stub)
        try await viewModel.load(userId: "u1", month: "2026-07", referenceDate: julyDate(15))
        let stampAfterLoad = viewModel.lastUpdatedAt

        stub.push(expenses)
        await drainMainQueue()

        #expect(viewModel.lastUpdatedAt == stampAfterLoad)
    }

    @Test("A snapshot for a month Home is no longer showing is ignored")
    func staleMonthSnapshotIgnored() async throws {
        let stub = LiveExpensesServiceStub(monthData: ["2026-07": [makeExpense("e1", amount: 20)]])
        let viewModel = makeViewModel(stub)
        try await viewModel.load(userId: "u1", month: "2026-07", referenceDate: julyDate(15))

        // Home moves on; model a July delivery that was already in flight.
        viewModel.startLiveUpdates(userId: "u1", month: "2026-08")
        stub.push([makeExpense("july-only", amount: 999)])
        await drainMainQueue()

        #expect(viewModel.totalSpent == 20)
    }
}
