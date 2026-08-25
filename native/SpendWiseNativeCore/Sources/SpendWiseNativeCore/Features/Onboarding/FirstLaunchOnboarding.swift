import Foundation

// MARK: - Personalization

/// The smallest useful set of answers from first-run onboarding. These values
/// are deliberately enum-only: onboarding never stores income, balances, free
/// text, contacts, or any other sensitive financial detail.
public struct OnboardingPersonalization: Codable, Equatable, Sendable {
    public var goal: OnboardingGoal?
    public var followUp: OnboardingFollowUpChoice?
    public var addMethod: OnboardingAddMethod?
    public var checkIn: OnboardingCheckInPreference?
    public var currencyChoice: OnboardingCurrencyChoice?

    public init(
        goal: OnboardingGoal? = nil,
        followUp: OnboardingFollowUpChoice? = nil,
        addMethod: OnboardingAddMethod? = nil,
        checkIn: OnboardingCheckInPreference? = nil,
        currencyChoice: OnboardingCurrencyChoice? = nil
    ) {
        self.goal = goal
        self.followUp = followUp
        self.addMethod = addMethod
        self.checkIn = checkIn
        self.currencyChoice = currencyChoice
        normalizeFollowUp()
    }

    /// A goal change invalidates the previous goal's follow-up rather than
    /// quietly carrying an unrelated answer into the new experience.
    public mutating func selectGoal(_ newGoal: OnboardingGoal) {
        goal = newGoal
        normalizeFollowUp()
    }

    public mutating func normalizeFollowUp() {
        guard let goal, let followUp, followUp.goal == goal else {
            followUp = nil
            return
        }
    }

    /// Goal + conditional follow-up + add method are the only required
    /// decisions. Check-ins and currency can always be skipped.
    public var requiredDecisionCount: Int {
        var count = 0
        if goal != nil { count += 1 }
        if followUp != nil { count += 1 }
        if addMethod != nil { count += 1 }
        return count
    }

    public var recommendedDestination: OnboardingDestination {
        if currencyChoice == .change {
            return .currencySettings
        }

        switch addMethod {
        case .connectBank:
            return .bankConnections
        case .appleWallet:
            return .walletImport
        case .naturalLanguage where goal == .understandSpending || goal == nil:
            return .expenseComposer
        default:
            break
        }

        switch goal {
        case .stayWithinLimit:
            return .budget
        case .rememberBills:
            return .bills
        case .splitCosts:
            return .split
        case .understandSpending, .none:
            return .home
        }
    }
}

public enum OnboardingGoal: String, Codable, CaseIterable, Identifiable, Sendable {
    case understandSpending
    case stayWithinLimit
    case rememberBills
    case splitCosts

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .understandSpending: return "Understand where my money goes"
        case .stayWithinLimit: return "Stay within a comfortable limit"
        case .rememberBills: return "Remember bills and subscriptions"
        case .splitCosts: return "Split costs fairly"
        }
    }

    public var icon: String {
        switch self {
        case .understandSpending: return "chart.bar.xaxis"
        case .stayWithinLimit: return "gauge.with.dots.needle.50percent"
        case .rememberBills: return "calendar.badge.clock"
        case .splitCosts: return "person.2.fill"
        }
    }

    public var followUpQuestion: String {
        switch self {
        case .understandSpending: return "Would daily or weekly insights feel more useful?"
        case .stayWithinLimit: return "How would you like to set your limits?"
        case .rememberBills: return "What should SpendWise help you remember?"
        case .splitCosts: return "Who do you usually split with?"
        }
    }

    public var pipResponse: String {
        switch self {
        case .understandSpending:
            return "I’ll turn spending into a few clear patterns, not a wall of charts."
        case .stayWithinLimit:
            return "I’ll keep the useful number visible: what feels safe to spend next."
        case .rememberBills:
            return "I’ll keep upcoming payments in view before they become surprises."
        case .splitCosts:
            return "Got it. I’ll show how a shared dinner becomes a clear balance."
        }
    }

    public var followUpChoices: [OnboardingFollowUpChoice] {
        OnboardingFollowUpChoice.allCases.filter { $0.goal == self }
    }
}

public enum OnboardingFollowUpChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case dailyInsights
    case weeklyInsights
    case oneMonthlyLimit
    case categoryLimits
    case subscriptions
    case householdBills
    case subscriptionsAndBills
    case friends
    case household
    case tripsAndGroups

    public var id: String { rawValue }

    public var goal: OnboardingGoal {
        switch self {
        case .dailyInsights, .weeklyInsights:
            return .understandSpending
        case .oneMonthlyLimit, .categoryLimits:
            return .stayWithinLimit
        case .subscriptions, .householdBills, .subscriptionsAndBills:
            return .rememberBills
        case .friends, .household, .tripsAndGroups:
            return .splitCosts
        }
    }

    public var title: String {
        switch self {
        case .dailyInsights: return "Daily insights"
        case .weeklyInsights: return "Weekly insights"
        case .oneMonthlyLimit: return "One monthly limit"
        case .categoryLimits: return "Limits by category"
        case .subscriptions: return "Subscriptions"
        case .householdBills: return "Household bills"
        case .subscriptionsAndBills: return "Both"
        case .friends: return "Friends"
        case .household: return "Household"
        case .tripsAndGroups: return "Trips and groups"
        }
    }

    public var icon: String {
        switch self {
        case .dailyInsights: return "sun.max.fill"
        case .weeklyInsights: return "calendar"
        case .oneMonthlyLimit: return "circle.dashed"
        case .categoryLimits: return "square.grid.2x2.fill"
        case .subscriptions: return "repeat"
        case .householdBills: return "house.fill"
        case .subscriptionsAndBills: return "rectangle.stack.fill"
        case .friends: return "person.2.fill"
        case .household: return "house.and.flag.fill"
        case .tripsAndGroups: return "airplane"
        }
    }

    public var pipResponse: String {
        switch self {
        case .dailyInsights: return "I’ll keep each day understandable in one glance."
        case .weeklyInsights: return "I’ll gather the week into one calm, useful recap."
        case .oneMonthlyLimit: return "One clear number first. You can add detail later."
        case .categoryLimits: return "I’ll separate the categories that need their own guardrails."
        case .subscriptions: return "Recurring charges will have one home and a clear next date."
        case .householdBills: return "Rent and utilities will stay visible before they are due."
        case .subscriptionsAndBills: return "I’ll keep recurring payments together without mixing them up."
        case .friends: return "A quick dinner split will stay simple and explainable."
        case .household: return "Shared household costs will remain clear over time."
        case .tripsAndGroups: return "Each trip can become its own shared money space."
        }
    }
}

public enum OnboardingAddMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case naturalLanguage
    case connectBank
    case appleWallet
    case later

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .naturalLanguage: return "Type it naturally"
        case .connectBank: return "Connect my bank"
        case .appleWallet: return "Import from Apple Wallet"
        case .later: return "I’ll decide later"
        }
    }

    public var subtitle: String {
        switch self {
        case .naturalLanguage: return "Try phrases like ‘chai 40 yesterday’."
        case .connectBank: return "Bring in transactions after a secure connection."
        case .appleWallet: return "Review Wallet activity before saving it."
        case .later: return "Manual entry stays one tap away."
        }
    }

    public var icon: String {
        switch self {
        case .naturalLanguage: return "sparkles"
        case .connectBank: return "building.columns.fill"
        case .appleWallet: return "wallet.pass.fill"
        case .later: return "hand.tap.fill"
        }
    }

    public var pipResponse: String {
        switch self {
        case .naturalLanguage: return "Write it the way you remember it. I’ll fill the details."
        case .connectBank: return "I’ll open the secure bank connection only after setup is finished."
        case .appleWallet: return "Nothing is saved blindly. You’ll review every Wallet import first."
        case .later: return "No pressure. The fastest manual add is always available."
        }
    }
}

public enum OnboardingCheckInPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case afterSpending
    case evening
    case weekly
    case none

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .afterSpending: return "After I spend"
        case .evening: return "Each evening"
        case .weekly: return "Once a week"
        case .none: return "No reminders"
        }
    }

    public var icon: String {
        switch self {
        case .afterSpending: return "checkmark.circle.fill"
        case .evening: return "moon.stars.fill"
        case .weekly: return "calendar.badge.clock"
        case .none: return "bell.slash.fill"
        }
    }

    public var pipResponse: String {
        switch self {
        case .afterSpending: return "I’ll keep each save confirmation useful and brief."
        case .evening: return "I’ll ask once in the evening if anything was missed."
        case .weekly: return "I’ll send one calm weekly recap instead of daily noise."
        case .none: return "Understood. SpendWise will stay quiet until you open it."
        }
    }
}

public enum OnboardingCurrencyChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case useSuggested
    case change

    public var id: String { rawValue }
}

public enum OnboardingDestination: String, Codable, Equatable, Sendable {
    case home
    case expenseComposer
    case budget
    case bills
    case split
    case bankConnections
    case walletImport
    case currencySettings

    public var actionTitle: String {
        switch self {
        case .home: return "Open SpendWise"
        case .expenseComposer: return "Try natural add"
        case .budget: return "Set my limit"
        case .bills: return "Add a bill"
        case .split: return "Open Split"
        case .bankConnections: return "Connect my bank"
        case .walletImport: return "Review Wallet imports"
        case .currencySettings: return "Change currency"
        }
    }
}

/// User-scoped persistence prevents a second account on the same iPhone from
/// inheriting the first account's onboarding choices.
public struct OnboardingPersonalizationStore {
    private let userDefaults: UserDefaults
    private let keyPrefix = "spendwise.onboarding.personalization"

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public func load(userId: String) -> OnboardingPersonalization? {
        guard !userId.isEmpty,
              let data = userDefaults.data(forKey: key(for: userId)),
              var value = try? JSONDecoder().decode(OnboardingPersonalization.self, from: data)
        else {
            return nil
        }
        value.normalizeFollowUp()
        return value
    }

    public func save(_ personalization: OnboardingPersonalization, userId: String) {
        guard !userId.isEmpty,
              let data = try? JSONEncoder().encode(personalization)
        else {
            return
        }
        userDefaults.set(data, forKey: key(for: userId))
    }

    private func key(for userId: String) -> String {
        "\(keyPrefix).\(userId)"
    }
}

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
