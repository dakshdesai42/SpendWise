import Foundation

// MARK: - LiveSubscription
//
// The app's one abstraction for "the backend will keep telling me about this
// until I say stop". Core owns only this; Firebase's concrete
// `ListenerRegistration` never crosses into the package.
//
// Split has worked this way from the start — its tab stays current across
// members and devices with no pull-to-refresh. Personal data did not: every
// read was one-shot, every write was followed by a manual reload, and a
// server-side write (a Plaid bank import) was invisible until the user
// happened to refresh. `observeExpenses` on `ExpensesService` closes that
// gap, and this is the handle it returns.

/// A cancellable live backend subscription.
///
/// Implementations must be safe to `cancel()` more than once, and must stop
/// delivering updates as soon as `cancel()` returns.
public protocol LiveSubscription: Sendable {
    func cancel()
}

/// A `LiveSubscription` backed by a closure. Useful for fakes, previews and
/// tests, and for composing several registrations into one handle.
public final class ClosureLiveSubscription: LiveSubscription, @unchecked Sendable {
    private let lock = NSLock()
    private var onCancel: (() -> Void)?

    public init(onCancel: @escaping () -> Void) {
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
        cancel()
    }
}

/// A subscription that is already finished. Returned when a request is
/// well-formed but there is nothing to observe (an empty user id, say), so
/// callers can hold a non-optional handle without special cases.
public struct InertLiveSubscription: LiveSubscription {
    public init() {}
    public func cancel() {}
}
