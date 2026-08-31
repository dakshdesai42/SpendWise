import Foundation

// MARK: - Analytics Events
//
// PRIVACY CONTRACT (money app — extra clean):
//   Parameters may ONLY be: enum-like strings (category keys, modes,
//   frequencies), counts, booleans, durations, and opaque record ids.
//   NEVER: amounts, merchant names, notes, goal names, emails, search
//   queries, or anything a user typed. If a new event needs a typed
//   value, it doesn't belong in analytics.

public enum AnalyticsEvent: Sendable {
    // App lifecycle
    case appLaunched(configuration: String, version: String, build: String)

    // Onboarding
    case onboardingShown
    case onboardingStepSelected(step: String)
    case onboardingPreferenceSelected(kind: String, value: String)
    case onboardingCompleted(skipped: Bool)

    // Expenses
    case expenseAdded(category: String, currency: String, isRecurring: Bool, isAvoidable: Bool)
    case expenseUpdated(expenseId: String, category: String)
    case expenseDeleted(expenseId: String)

    // Budget
    case budgetSet(month: String, categoryCount: Int)
    case budgetDeleted(month: String)

    // Goals
    case goalCreated
    case goalContribution(goalId: String)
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
    case settingsOpened
    case privacyPolicyOpened
    case supportOpened
    case reportProblemOpened
    case diagnosticsOpened
    case notificationPreferenceChanged(kind: String, enabled: Bool)
    case appLockChanged(enabled: Bool)

    // Funnels & habit loops (see privacy contract above)
    case addExpenseStarted(type: String, mode: String)
    case quickAddUsed(fieldsParsed: Int)
    case quickAddParseFailed
    case smartCategoryAccepted
    case smartCategoryCorrected
    case searchUsed(scope: String)
    case splitGroupCreated(kind: String, memberCount: Int)
    case splitExpenseAdded(participantCount: Int, isGroup: Bool, customSplit: Bool)
    case splitwiseImported(bills: Int, payments: Int)
    case settlementCompleted(scope: String)
    /// A settle/mark-paid write that did not go through, tagged by why (an
    /// offline park is NOT a failure and is never sent here). This is the
    /// visibility we lacked — settle failure rate was invisible until a user
    /// complained.
    case splitSettleFailed(scope: String, reason: String)
    /// The debug symmetry audit found a ledger that doesn't balance both
    /// ways (double-count, one-sided FX, currency mixing). Shipped in RELEASE
    /// as telemetry — the thing that quietly flipped a balance now announces
    /// itself instead of waiting for a screenshot.
    case splitLedgerAnomaly(kind: String, currency: String)
    case notificationEnabled(kind: String)
    case themeChanged(mode: String)
    case homeLoadTime(ms: Int)
    case appOpenedFromNotification(destination: String)
    case streakDayCompleted(length: Int, isRecord: Bool)

    public var name: String {
        switch self {
        case .appLaunched:           return "app_launched"
        case .onboardingShown:       return "onboarding_shown"
        case .onboardingStepSelected:return "onboarding_step_selected"
        case .onboardingPreferenceSelected:
            return "onboarding_preference_selected"
        case .onboardingCompleted:   return "onboarding_completed"
        case .expenseAdded:          return "add_expense_saved"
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
        case .settingsOpened:        return "settings_opened"
        case .privacyPolicyOpened:   return "privacy_policy_opened"
        case .supportOpened:         return "support_opened"
        case .reportProblemOpened:   return "report_problem_opened"
        case .diagnosticsOpened:     return "diagnostics_opened"
        case .notificationPreferenceChanged:
            return "notification_preference_changed"
        case .appLockChanged:        return "app_lock_changed"
        case .addExpenseStarted:     return "add_expense_started"
        case .quickAddUsed:          return "quick_add_used"
        case .quickAddParseFailed:   return "quick_add_parse_failed"
        case .smartCategoryAccepted: return "smart_category_accepted"
        case .smartCategoryCorrected:return "smart_category_corrected"
        case .searchUsed:            return "search_used"
        case .splitGroupCreated:     return "split_group_created"
        case .splitExpenseAdded:     return "split_expense_added"
        case .splitwiseImported:     return "splitwise_imported"
        case .settlementCompleted:   return "settlement_completed"
        case .splitSettleFailed:     return "split_settle_failed"
        case .splitLedgerAnomaly:    return "split_ledger_anomaly"
        case .notificationEnabled:   return "notification_enabled"
        case .themeChanged:          return "theme_changed"
        case .homeLoadTime:          return "home_load_time_ms"
        case .appOpenedFromNotification: return "app_opened_from_notification"
        case .streakDayCompleted:    return "streak_day_completed"
        }
    }

    public var parameters: [String: String] {
        switch self {
        case .appLaunched(let configuration, let version, let build):
            return ["configuration": configuration, "version": version, "build": build]
        case .onboardingShown:
            return [:]
        case .onboardingStepSelected(let step):
            return ["step": step]
        case .onboardingPreferenceSelected(let kind, let value):
            return ["kind": kind, "value": value]
        case .onboardingCompleted(let skipped):
            return ["skipped": "\(skipped)"]
        case .expenseAdded(let category, let currency, let isRecurring, let isAvoidable):
            return [
                "category": category,
                "currency": currency,
                "is_recurring": "\(isRecurring)",
                "is_avoidable": "\(isAvoidable)"
            ]
        case .expenseUpdated(let expenseId, let category):
            return ["expense_id": expenseId, "category": category]
        case .expenseDeleted(let expenseId):
            return ["expense_id": expenseId]
        case .budgetSet(let month, let categoryCount):
            return ["month": month, "category_count": "\(categoryCount)"]
        case .budgetDeleted(let month):
            return ["month": month]
        case .goalCreated:
            return [:]
        case .goalContribution(let goalId):
            return ["goal_id": goalId]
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
        case .addExpenseStarted(let type, let mode):
            return ["type": type, "mode": mode]
        case .quickAddUsed(let fieldsParsed):
            return ["fields_parsed": "\(fieldsParsed)"]
        case .quickAddParseFailed:
            return [:]
        case .smartCategoryAccepted, .smartCategoryCorrected:
            return [:]
        case .searchUsed(let scope):
            return ["scope": scope]
        case .splitGroupCreated(let kind, let memberCount):
            return ["kind": kind, "member_count": "\(memberCount)"]
        case .splitExpenseAdded(let participantCount, let isGroup, let customSplit):
            return [
                "participant_count": "\(participantCount)",
                "is_group": "\(isGroup)",
                "custom_split": "\(customSplit)"
            ]
        case .settlementCompleted(let scope):
            return ["scope": scope]
        case .splitSettleFailed(let scope, let reason):
            return ["scope": scope, "reason": reason]
        case .splitLedgerAnomaly(let kind, let currency):
            return ["kind": kind, "currency": currency]
        case .splitwiseImported(let bills, let payments):
            return ["bills": "\(bills)", "payments": "\(payments)"]
        case .notificationEnabled(let kind):
            return ["kind": kind]
        case .themeChanged(let mode):
            return ["mode": mode]
        case .homeLoadTime(let ms):
            return ["ms": "\(ms)"]
        case .appOpenedFromNotification(let destination):
            return ["destination": destination]
        case .streakDayCompleted(let length, let isRecord):
            return ["length": "\(length)", "is_record": "\(isRecord)"]
        case .accountDeleted, .signedOut, .profileUpdated:
            return [:]
        case .currencyChanged(let newCurrency):
            return ["new_currency": newCurrency]
        case .settingsOpened, .privacyPolicyOpened, .supportOpened, .reportProblemOpened, .diagnosticsOpened:
            return [:]
        case .notificationPreferenceChanged(let kind, let enabled):
            return ["kind": kind, "enabled": "\(enabled)"]
        case .appLockChanged(let enabled):
            return ["enabled": "\(enabled)"]
        }
    }
}

// MARK: - Analytics Protocol

public protocol AnalyticsService: Sendable {
    func track(_ event: AnalyticsEvent)
}

public protocol CrashReportingService: Sendable {
    func setUser(id: String?, email: String?, currency: String?)
    func setValue(_ value: String, forKey key: String)
    func record(_ error: Error, context: String)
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

// MARK: - Shared Crash Reporter

public final class CrashReporter: @unchecked Sendable {
    public static let shared = CrashReporter()

    private let lock = NSLock()
    private var _service: CrashReportingService?

    public init() {}

    public func configure(service: CrashReportingService) {
        lock.lock()
        _service = service
        lock.unlock()
    }

    public func setUser(id: String?, email: String?, currency: String?) {
        lock.lock()
        let service = _service
        lock.unlock()
        service?.setUser(id: id, email: email, currency: currency)
    }

    public func setValue(_ value: String, forKey key: String) {
        lock.lock()
        let service = _service
        lock.unlock()
        service?.setValue(value, forKey: key)
    }

    public func record(_ error: Error, context: String) {
        lock.lock()
        let service = _service
        lock.unlock()
        service?.record(error, context: context)
    }
}
