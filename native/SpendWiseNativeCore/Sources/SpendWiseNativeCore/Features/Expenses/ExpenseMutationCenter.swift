import Foundation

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
}

public enum ExpenseMutationCenter {
    public static let notificationName = Notification.Name("SpendWiseExpenseMutationDidChange")

    public static func post(_ event: ExpenseMutationEvent) {
        NotificationCenter.default.post(name: notificationName, object: event)
    }

    public static func event(from notification: Notification) -> ExpenseMutationEvent? {
        notification.object as? ExpenseMutationEvent
    }
}
