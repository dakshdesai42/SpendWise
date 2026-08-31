import Foundation

// MARK: - ExpenseMutationCenter
//
// The original, untyped expense broadcast. It now forwards to `AppEventBus`
// and remains only as a compatibility shim.
//
// Why it still exists rather than being deleted outright: there are a dozen
// `ExpenseMutationCenter.post(...)` call sites across the expenses view model
// and the test suite, plus one `NotificationCenter.publisher(for:)` in the
// SwiftUI host. Forwarding lets the typed bus become the real channel
// immediately, without a single-commit rewrite of all of them.
//
// Do NOT add new subscribers here — subscribe to `AppEventBus` instead, and
// switch over `AppEvent` exhaustively. The whole point of the new bus is that
// a missing case is a compile error; a listener on this shim gets the old
// silent behaviour back.

public enum ExpenseMutationEvent: Sendable, Equatable {
    case added(Expense)
    case updated(previous: Expense, current: Expense)
    case deleted(Expense)

    public var primaryExpense: Expense {
        switch self {
        case .added(let expense), .deleted(let expense):
            return expense
        case .updated(_, let current):
            return current
        }
    }

    /// The typed equivalent on the new bus.
    public var appEvent: AppEvent {
        switch self {
        case .added(let expense):
            return .expenseAdded(expense)
        case .updated(let previous, let current):
            return .expenseUpdated(previous: previous, current: current)
        case .deleted(let expense):
            return .expenseDeleted(expense)
        }
    }
}

public enum ExpenseMutationCenter {
    public static let notificationName = Notification.Name("SpendWiseExpenseMutationDidChange")

    /// Publishes on BOTH channels: the typed bus (the real one) and the
    /// legacy notification (for the host view's `onReceive`, which only needs
    /// to know that *something* changed).
    ///
    /// `@MainActor` because `AppEventBus.post` is, and hopping asynchronously
    /// instead would decouple the two channels: subscribers on the typed bus
    /// would hear about the mutation *after* the NotificationCenter listeners,
    /// so a view could refresh from one signal while the other's state hadn't
    /// landed. Every caller is already a main-actor UI or view-model path, so
    /// requiring it here costs nothing and keeps delivery synchronous and
    /// ordered.
    @MainActor
    public static func post(_ event: ExpenseMutationEvent) {
        AppEventBus.shared.post(event.appEvent)
        NotificationCenter.default.post(name: notificationName, object: event)
    }

    public static func event(from notification: Notification) -> ExpenseMutationEvent? {
        notification.object as? ExpenseMutationEvent
    }
}
