import Foundation

// MARK: - Analytics Events

public enum AnalyticsEvent: Sendable {
    // Expenses
    case expenseAdded(amount: Decimal, category: String, currency: String, isRecurring: Bool, isAvoidable: Bool)
    case expenseUpdated(expenseId: String, category: String)
    case expenseDeleted(expenseId: String)

    // Budget
    case budgetSet(month: String, amount: Decimal, categoryCount: Int)
    case budgetDeleted(month: String)

    // Goals
    case goalCreated(name: String, targetAmount: Decimal)
    case goalContribution(goalId: String, amount: Decimal)
    case goalDeleted(goalId: String)

    // Recurring / Bills
    case recurringRuleCreated(frequency: String)
    case recurringRuleDeleted(ruleId: String)
    case billMarkedPaid(ruleId: String)
    case billSkipped(ruleId: String)

    // Account
    case accountDeleted
    case signedOut
    case currencyChanged(newCurrency: String)
    case profileUpdated

    public var name: String {
        switch self {
        case .expenseAdded:          return "expense_added"
        case .expenseUpdated:        return "expense_updated"
        case .expenseDeleted:        return "expense_deleted"
        case .budgetSet:             return "budget_set"
        case .budgetDeleted:         return "budget_deleted"
        case .goalCreated:           return "goal_created"
        case .goalContribution:      return "goal_contribution"
        case .goalDeleted:           return "goal_deleted"
        case .recurringRuleCreated:  return "recurring_rule_created"
        case .recurringRuleDeleted:  return "recurring_rule_deleted"
        case .billMarkedPaid:        return "bill_marked_paid"
        case .billSkipped:           return "bill_skipped"
        case .accountDeleted:        return "account_deleted"
        case .signedOut:             return "signed_out"
        case .currencyChanged:       return "currency_changed"
        case .profileUpdated:        return "profile_updated"
        }
    }

    public var parameters: [String: String] {
        switch self {
        case .expenseAdded(let amount, let category, let currency, let isRecurring, let isAvoidable):
            return [
                "amount": "\(amount)",
                "category": category,
                "currency": currency,
                "is_recurring": "\(isRecurring)",
                "is_avoidable": "\(isAvoidable)"
            ]
        case .expenseUpdated(let expenseId, let category):
            return ["expense_id": expenseId, "category": category]
        case .expenseDeleted(let expenseId):
            return ["expense_id": expenseId]
        case .budgetSet(let month, let amount, let categoryCount):
            return ["month": month, "amount": "\(amount)", "category_count": "\(categoryCount)"]
        case .budgetDeleted(let month):
            return ["month": month]
        case .goalCreated(let name, let targetAmount):
            return ["name": name, "target_amount": "\(targetAmount)"]
        case .goalContribution(let goalId, let amount):
            return ["goal_id": goalId, "amount": "\(amount)"]
        case .goalDeleted(let goalId):
            return ["goal_id": goalId]
        case .recurringRuleCreated(let frequency):
            return ["frequency": frequency]
        case .recurringRuleDeleted(let ruleId):
            return ["rule_id": ruleId]
        case .billMarkedPaid(let ruleId):
            return ["rule_id": ruleId]
        case .billSkipped(let ruleId):
            return ["rule_id": ruleId]
        case .accountDeleted, .signedOut, .profileUpdated:
            return [:]
        case .currencyChanged(let newCurrency):
            return ["new_currency": newCurrency]
        }
    }
}

// MARK: - Analytics Protocol

public protocol AnalyticsService: Sendable {
    func track(_ event: AnalyticsEvent)
}

// MARK: - Shared Tracker

public final class AnalyticsTracker: @unchecked Sendable {
    public static let shared = AnalyticsTracker()

    private let lock = NSLock()
    private var _service: AnalyticsService?

    public init() {}

    public func configure(service: AnalyticsService) {
        lock.lock()
        _service = service
        lock.unlock()
    }

    public func track(_ event: AnalyticsEvent) {
        lock.lock()
        let service = _service
        lock.unlock()
        service?.track(event)
    }
}
