import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - AppEventBus
//
// The bus replaced a NotificationCenter channel whose payload was `Any`.
// Every listener did `as? ExpenseMutationEvent` and returned silently on
// failure, so a new kind of event was delivered to nobody, with no error at
// build time or run time.
//
// The tests below cover the mechanics. The property that actually prevents
// the bug — an exhaustive `switch` in each consumer, so a new case fails to
// compile — cannot be asserted at runtime by design; it is enforced by the
// compiler in `DashboardViewModel.handleAppEvent` and
// `BudgetViewModel.handleAppEvent`, both of which deliberately have no
// `default:` clause.

private func dec(_ s: String) -> Decimal { Decimal(string: s)! }

private func expense(_ id: String, _ amount: Decimal = 10, user: String = "u1") -> Expense {
    Expense(
        id: id, userId: user, note: id,
        category: "food", amount: amount, currency: "USD",
        date: Date(timeIntervalSince1970: 1_700_000_000),
        month: "2026-07", type: .expense
    )
}

@Suite("App event bus")
@MainActor
struct AppEventBusTests {

    @Test("A subscriber receives what was posted")
    func deliversEvents() {
        let bus = AppEventBus()
        var received: [AppEvent] = []
        let token = bus.subscribe { received.append($0) }

        bus.post(.expenseAdded(expense("e1")))
        bus.post(.expenseDeleted(expense("e2")))

        #expect(received.count == 2)
        #expect(received.first == .expenseAdded(expense("e1")))
        withExtendedLifetime(token) {}
    }

    @Test("Every subscriber gets every event")
    func fansOut() {
        let bus = AppEventBus()
        var first = 0
        var second = 0
        let a = bus.subscribe { _ in first += 1 }
        let b = bus.subscribe { _ in second += 1 }

        bus.post(.expenseAdded(expense("e1")))

        #expect(first == 1)
        #expect(second == 1)
        withExtendedLifetime((a, b)) {}
    }

    /// Delivery is synchronous on purpose. The NotificationCenter version
    /// hopped through a `Task`, so a view model's state was briefly stale
    /// right after a write it had itself initiated.
    @Test("Delivery is synchronous, not deferred to a later turn")
    func deliversSynchronously() {
        let bus = AppEventBus()
        var seen = false
        let token = bus.subscribe { _ in seen = true }

        bus.post(.expenseAdded(expense("e1")))

        // No await, no yield — already true.
        #expect(seen)
        withExtendedLifetime(token) {}
    }

    @Test("Cancelling stops delivery")
    func cancelStopsDelivery() {
        let bus = AppEventBus()
        var count = 0
        let token = bus.subscribe { _ in count += 1 }

        bus.post(.expenseAdded(expense("e1")))
        token.cancel()
        bus.post(.expenseAdded(expense("e2")))

        #expect(count == 1)
        #expect(bus.subscriberCount == 0)
    }

    @Test("Cancelling twice is harmless")
    func cancelIsIdempotent() {
        let bus = AppEventBus()
        let token = bus.subscribe { _ in }

        token.cancel()
        token.cancel()

        #expect(bus.subscriberCount == 0)
    }

    /// Consumers hold the token as a stored property; when the consumer is
    /// deallocated the token goes with it and the subscription must end.
    /// Otherwise the bus leaks a closure capturing a dead view model.
    @Test("Dropping the token unsubscribes")
    func releasingTheTokenUnsubscribes() {
        let bus = AppEventBus()
        do {
            let token = bus.subscribe { _ in }
            #expect(bus.subscriberCount == 1)
            withExtendedLifetime(token) {}
        }
        #expect(bus.subscriberCount == 0)
    }

    /// The handler list is snapshotted before delivery, so a handler that
    /// cancels or subscribes mid-delivery cannot invalidate the iteration.
    @Test("A handler may cancel itself while being called")
    func handlerMayCancelDuringDelivery() {
        let bus = AppEventBus()
        var token: AppEventSubscription?
        var count = 0
        token = bus.subscribe { _ in
            count += 1
            token?.cancel()
        }

        bus.post(.expenseAdded(expense("e1")))
        bus.post(.expenseAdded(expense("e2")))

        #expect(count == 1)
    }

    @Test("Separate buses do not see each other's events")
    func busesAreIsolated() {
        let one = AppEventBus()
        let two = AppEventBus()
        var seen = 0
        let token = two.subscribe { _ in seen += 1 }

        one.post(.expenseAdded(expense("e1")))

        #expect(seen == 0)
        withExtendedLifetime(token) {}
    }
}

// MARK: - Event shape

@Suite("App events carry their meaning in the type")
struct AppEventShapeTests {

    /// The old closure was `(String, String, Decimal?)`. Two of the three were
    /// `String`, so swapping them compiled and silently corrupted the
    /// personal↔split bridge. Named fields make that impossible.
    @Test("A split record change names its fields")
    func splitChangeIsNamed() {
        let change = SplitRecordChange(splitExpenseId: "se1", userId: "u1", newShare: dec("12.50"))

        #expect(change.splitExpenseId == "se1")
        #expect(change.userId == "u1")
        #expect(change.newShare == dec("12.50"))
        #expect(!change.isUnlink)
    }

    /// nil means "the record is gone, unlink the personal expense", NOT "your
    /// share is zero" — a real and different value meaning someone covered
    /// you entirely. That distinction lived only in a comment before.
    @Test("A nil share means unlink, and zero does not")
    func nilShareMeansUnlink() {
        #expect(SplitRecordChange(splitExpenseId: "se1", userId: "u1", newShare: nil).isUnlink)
        #expect(!SplitRecordChange(splitExpenseId: "se1", userId: "u1", newShare: 0).isUnlink)
    }

    @Test("primaryExpense answers for expense events and refuses for the others")
    func primaryExpenseIsHonest() {
        #expect(AppEvent.expenseAdded(expense("e1")).primaryExpense?.id == "e1")
        #expect(AppEvent.expenseDeleted(expense("e2")).primaryExpense?.id == "e2")
        // An edit reports the CURRENT state, which is what consumers patch in.
        #expect(
            AppEvent.expenseUpdated(previous: expense("old"), current: expense("new"))
                .primaryExpense?.id == "new"
        )
        // Not about one expense — nil rather than a misleading stand-in.
        let change = SplitRecordChange(splitExpenseId: "se1", userId: "u1", newShare: nil)
        #expect(AppEvent.splitRecordChanged(change).primaryExpense == nil)
    }
}

// MARK: - The compatibility shim

@Suite("The legacy expense center forwards to the bus")
@MainActor
struct ExpenseMutationCenterBridgeTests {

    /// A dozen call sites still post through `ExpenseMutationCenter`. They
    /// must reach the typed bus unchanged, or migrating the consumers would
    /// have silently disconnected them.
    @Test("Posting the old way arrives on the new bus")
    func legacyPostReachesTheBus() {
        var received: [AppEvent] = []
        let token = AppEventBus.shared.subscribe { received.append($0) }

        ExpenseMutationCenter.post(.added(expense("e1")))

        #expect(received == [.expenseAdded(expense("e1"))])
        token.cancel()
    }

    @Test("Every legacy case maps to the matching typed case")
    func everyCaseMaps() {
        let added = ExpenseMutationEvent.added(expense("a"))
        let deleted = ExpenseMutationEvent.deleted(expense("d"))
        let updated = ExpenseMutationEvent.updated(previous: expense("old"), current: expense("new"))

        #expect(added.appEvent == .expenseAdded(expense("a")))
        #expect(deleted.appEvent == .expenseDeleted(expense("d")))
        #expect(updated.appEvent == .expenseUpdated(previous: expense("old"), current: expense("new")))
    }
}

// MARK: - Consumers

@Suite("Consumers react to typed events")
@MainActor
struct AppEventConsumerTests {

    private final class EmptyExpenses: ExpensesService, @unchecked Sendable {
        func expenses(userId: String, month: String) async throws -> [Expense] { [] }
        func addExpense(_ expense: Expense) async throws {}
        func updateExpense(_ expense: Expense) async throws {}
        func deleteExpense(userId: String, expenseId: String, month: String) async throws {}
    }

    private final class NoRules: RecurringService, @unchecked Sendable {
        func recurringRules(userId: String) async throws -> [RecurringRule] { [] }
        func autoPost(userId: String, month: String) async throws {}
        func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal?) async throws {}
        func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws {}
        func deleteRecurringRule(userId: String, ruleId: String) async throws {}
        func createRecurringRule(userId: String, rule: RecurringRule) async throws {}
        func updateRecurringRule(userId: String, rule: RecurringRule) async throws {}
        func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws {}
    }

    /// Home patches its in-memory month from the event rather than refetching.
    @Test("Home folds a posted expense into the month it is showing")
    func dashboardAppliesAddedExpense() async throws {
        let bus = AppEventBus()
        let viewModel = DashboardViewModel(
            expensesService: EmptyExpenses(),
            recurringService: NoRules(),
            eventBus: bus
        , snapshotStore: SnapshotStore.temporary())
        try await viewModel.load(userId: "u1", month: "2026-07")
        #expect(viewModel.totalSpent == 0)

        bus.post(.expenseAdded(expense("e1", dec("25.00"))))

        #expect(viewModel.totalSpent == dec("25.00"))
    }

    /// Events for a different account must not touch this one's figures —
    /// the guard that makes a shared singleton bus safe.
    @Test("An event for another user is ignored")
    func dashboardIgnoresOtherUsers() async throws {
        let bus = AppEventBus()
        let viewModel = DashboardViewModel(
            expensesService: EmptyExpenses(),
            recurringService: NoRules(),
            eventBus: bus
        , snapshotStore: SnapshotStore.temporary())
        try await viewModel.load(userId: "u1", month: "2026-07")

        bus.post(.expenseAdded(expense("theirs", dec("999"), user: "someone-else")))

        #expect(viewModel.totalSpent == 0)
    }

    /// A split change is deliberately a no-op on Home and Budget: the linked
    /// personal expense is rewritten by the expenses feature and arrives as
    /// its own `.expenseUpdated`. Handling both would double-count.
    @Test("A split record change does not itself move Home's totals")
    func splitChangeIsANoOpOnHome() async throws {
        let bus = AppEventBus()
        let viewModel = DashboardViewModel(
            expensesService: EmptyExpenses(),
            recurringService: NoRules(),
            eventBus: bus
        , snapshotStore: SnapshotStore.temporary())
        try await viewModel.load(userId: "u1", month: "2026-07")
        bus.post(.expenseAdded(expense("e1", dec("25.00"))))

        bus.post(.splitRecordChanged(
            SplitRecordChange(splitExpenseId: "se1", userId: "u1", newShare: dec("5"))
        ))

        #expect(viewModel.totalSpent == dec("25.00"))
    }
}
