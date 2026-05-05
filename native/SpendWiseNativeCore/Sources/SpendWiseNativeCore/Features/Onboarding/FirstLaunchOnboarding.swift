import Foundation

public enum FirstLaunchOnboardingStep: String, CaseIterable, Identifiable, Sendable {
    case currency
    case budget
    case firstExpense
    case recurringBill

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .currency:
            return "Set currency"
        case .budget:
            return "Add budget"
        case .firstExpense:
            return "Add first expense"
        case .recurringBill:
            return "Add recurring bill"
        }
    }

    public var subtitle: String {
        switch self {
        case .currency:
            return "Make every amount match your account."
        case .budget:
            return "Give the month a clear spending target."
        case .firstExpense:
            return "Start the activity history with one entry."
        case .recurringBill:
            return "Track rent, subscriptions, or utilities."
        }
    }

    public var actionTitle: String {
        switch self {
        case .currency:
            return "Choose"
        case .budget:
            return "Set"
        case .firstExpense:
            return "Add"
        case .recurringBill:
            return "Create"
        }
    }

    public var icon: String {
        switch self {
        case .currency:
            return "banknote.fill"
        case .budget:
            return "chart.pie.fill"
        case .firstExpense:
            return "plus.circle.fill"
        case .recurringBill:
            return "repeat.circle.fill"
        }
    }
}

public struct FirstLaunchOnboardingState: Equatable, Sendable {
    public let currencyCode: String
    public let hasBudget: Bool
    public let hasExpense: Bool
    public let hasRecurringBill: Bool

    public init(
        currencyCode: String,
        hasBudget: Bool,
        hasExpense: Bool,
        hasRecurringBill: Bool
    ) {
        self.currencyCode = currencyCode
        self.hasBudget = hasBudget
        self.hasExpense = hasExpense
        self.hasRecurringBill = hasRecurringBill
    }

    public func isComplete(_ step: FirstLaunchOnboardingStep) -> Bool {
        switch step {
        case .currency:
            return !currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .budget:
            return hasBudget
        case .firstExpense:
            return hasExpense
        case .recurringBill:
            return hasRecurringBill
        }
    }

    public var completedSteps: Int {
        FirstLaunchOnboardingStep.allCases.filter { isComplete($0) }.count
    }

    public var totalSteps: Int {
        FirstLaunchOnboardingStep.allCases.count
    }

    public var isComplete: Bool {
        completedSteps == totalSteps
    }

    public var nextStep: FirstLaunchOnboardingStep? {
        FirstLaunchOnboardingStep.allCases.first { !isComplete($0) }
    }
}
