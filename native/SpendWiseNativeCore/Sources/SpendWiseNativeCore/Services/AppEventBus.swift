import Foundation

// MARK: - AppEventBus
//
// One typed channel for the things that happen in one feature and matter to
// another.
//
// WHAT THIS REPLACES, and why it was a problem:
//
//   1. `ExpenseMutationCenter` posted through `NotificationCenter` with the
//      payload stuffed into `object` as `Any`. Every listener did
//      `as? ExpenseMutationEvent` and gave up silently on failure. Adding a
//      new kind of event compiled everywhere and did nothing anywhere — the
//      screens that should have handled it simply didn't, and no error was
//      raised at build time or at runtime.
//
//   2. `SplitViewModel.onSplitRecordChanged` was a closure taking
//      `(String, String, Decimal?)`. Three positional values, two of them
//      the same type, and the meaning of the third — nil means "unlink"
//      rather than "zero" — lived only in a comment. Swapping the first two
//      arguments would have compiled and silently corrupted the personal ↔
//      split bridge.
//
// THE PROPERTY THAT MATTERS: `AppEvent` is an enum, and consumers switch over
// it exhaustively. Add a case and every consumer that doesn't handle it fails
// to compile, with the compiler naming the file. That is the whole point —
// the bug moves from "discovered by a user weeks later" to "you can't build".
//
// Deliberately NOT built on NotificationCenter: the untyped `object` is the
// exact hazard being removed, and a typed façade over it would still be one
// bad cast away from the same silence.

// MARK: - The events

/// A change to the personal↔Split bridge.
///
/// A named struct rather than positional parameters, because two of the three
/// values are `String` and nothing but argument order distinguished them.
public struct SplitRecordChange: Sendable, Equatable {
    /// The shared Split record the personal expense is linked to.
    public let splitExpenseId: String
    /// Whose personal expense should be reconciled.
    public let userId: String
    /// The user's new share of the shared bill, in the bill's currency.
    ///
    /// `nil` means the split record is GONE, or this user is no longer part
    /// of it — the personal expense must be unlinked so budgets count the
    /// full amount again. It does NOT mean "a share of zero", which is a
    /// legitimate value meaning "someone else covered you entirely".
    public let newShare: Decimal?

    public init(splitExpenseId: String, userId: String, newShare: Decimal?) {
        self.splitExpenseId = splitExpenseId
        self.userId = userId
        self.newShare = newShare
    }

    /// True when the link should be broken rather than updated.
    public var isUnlink: Bool { newShare == nil }
}

/// Everything one feature tells the rest of the app about.
///
/// Adding a case here is intentionally a breaking change: every `switch` over
/// `AppEvent` must be updated before the project compiles again.
public enum AppEvent: Sendable, Equatable {
    /// A personal expense was created.
    case expenseAdded(Expense)
    /// A personal expense was edited. Both sides are carried because
    /// consumers patch their local state by removing the old and inserting
    /// the new — an edit can move an expense between months or categories.
    case expenseUpdated(previous: Expense, current: Expense)
    /// A personal expense was removed.
    case expenseDeleted(Expense)
    /// A shared Split record changed, so a linked personal expense needs
    /// reconciling. See `SplitRecordChange`.
    case splitRecordChanged(SplitRecordChange)

    /// The expense an event is primarily about, for consumers that only care
    /// which record moved. `nil` for events that aren't about one expense.
    public var primaryExpense: Expense? {
        switch self {
        case .expenseAdded(let expense), .expenseDeleted(let expense):
            return expense
        case .expenseUpdated(_, let current):
            return current
        case .splitRecordChanged:
            return nil
        }
    }
}

// MARK: - Subscription

/// Cancels on `cancel()` or on deallocation, whichever comes first.
///
/// Holding the token is what keeps a subscription alive. A consumer that
/// drops it stops receiving events — the desired behaviour for a view model
/// that has gone away, and the reason the bus holds no strong reference back
/// to its subscribers.
///
/// NOT main-actor isolated on purpose: a token is released whenever its owner
/// is deallocated, and that can happen on any thread. The bus's storage is
/// lock-protected precisely so this deinit is safe from anywhere.
public final class AppEventSubscription: @unchecked Sendable {
    private let lock = NSLock()
    private var onCancel: (() -> Void)?

    init(onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
    }

    public func cancel() {
        lock.lock()
        let block = onCancel
        onCancel = nil
        lock.unlock()
        block?()
    }

    deinit {
        onCancel?()
    }
}

// MARK: - The bus

/// Thread-safe by lock rather than by actor isolation.
///
/// An actor would force every `post` to be `await`ed, and these events are
/// posted from synchronous view-model code in the middle of a state update —
/// the hop would reintroduce exactly the "briefly stale after your own write"
/// behaviour this replaced.
public final class AppEventBus: @unchecked Sendable {
    /// The app-wide instance. Tests should make their own with `init()` so
    /// they never observe each other's events.
    public static let shared = AppEventBus()

    private let lock = NSLock()
    private var handlers: [UUID: @MainActor (AppEvent) -> Void] = [:]

    public init() {}

    /// Number of live subscribers. Exposed for tests asserting teardown.
    public var subscriberCount: Int {
        lock.lock(); defer { lock.unlock() }
        return handlers.count
    }

    /// Delivers `event` to every current subscriber, synchronously, in an
    /// unspecified order.
    ///
    /// `@MainActor` because every producer is a main-actor view model and
    /// every consumer needs main-actor state. Declaring it here means the
    /// compiler enforces that, rather than a `MainActor.assumeIsolated` in
    /// each handler that would trap if the invariant were ever broken.
    ///
    /// Synchronous delivery is deliberate: the NotificationCenter version
    /// hopped through a `Task`, so a consumer's state was briefly stale
    /// immediately after a write it had itself initiated.
    ///
    /// Handlers are copied out before any is called, so a handler may
    /// subscribe or cancel while being invoked without deadlocking on the
    /// lock or invalidating the iteration.
    @MainActor
    public func post(_ event: AppEvent) {
        lock.lock()
        let snapshot = Array(handlers.values)
        lock.unlock()
        for handler in snapshot {
            handler(event)
        }
    }

    /// Registers `handler` until the returned token is cancelled or released.
    /// Keep the token: dropping it unsubscribes.
    @MainActor
    public func subscribe(_ handler: @escaping @MainActor (AppEvent) -> Void) -> AppEventSubscription {
        let id = UUID()
        lock.lock()
        handlers[id] = handler
        lock.unlock()
        return AppEventSubscription { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.handlers.removeValue(forKey: id)
            self.lock.unlock()
        }
    }

    /// Test helper: drop every subscriber.
    public func removeAllSubscribers() {
        lock.lock()
        handlers.removeAll()
        lock.unlock()
    }
}
