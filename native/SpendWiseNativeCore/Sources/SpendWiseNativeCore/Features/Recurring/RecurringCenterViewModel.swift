import Foundation
import Observation

@MainActor
@Observable
public final class RecurringCenterViewModel {

    // MARK: - Published State

    public private(set) var recurringRules: [RecurringRule] = []
    public private(set) var upcomingBills: [UpcomingBill] = []
    public private(set) var isLoading = false
    public private(set) var isMutating = false
    public private(set) var errorMessage: String?
    public private(set) var hasLoadedOnce = false
    public private(set) var lastUpdatedAt: Date?

    /// Callback for the host to sync bill reminders after mutations.
    public var onBillActionCompleted: (() async -> Void)?

    // MARK: - Computed

    public var activeRules: [RecurringRule] {
        recurringRules.filter(\.isActive)
    }

    public var pausedRules: [RecurringRule] {
        recurringRules.filter { !$0.isActive }
    }

    public var dueThisWeek: [UpcomingBill] {
        let calendar = Calendar.current
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: Date()) ?? Date()
        return upcomingBills.filter { $0.dueDate <= weekEnd }
    }

    public var dueThisWeekTotal: Decimal {
        dueThisWeek.reduce(0) { $0 + $1.amount }
    }

    public var monthlyRecurringTotal: Decimal {
        activeRules.reduce(Decimal.zero) { total, rule in
            total + monthlyEquivalent(amount: rule.amount, frequency: rule.frequency)
        }
    }

    public var activeBillsCount: Int {
        activeRules.count
    }

    // MARK: - Dependencies

    private let recurringService: RecurringService
    private let calculator: UpcomingBillsCalculator

    private var lastUserId: String = ""
    private var cachedSkippedKeys: Set<String> = []

    // MARK: - Init

    public init(recurringService: RecurringService) {
        self.recurringService = recurringService
        self.calculator = UpcomingBillsCalculator()
    }

    // MARK: - Load

    public func load(
        userId: String,
        referenceDate: Date = Date(),
        daysAhead: Int = 30
    ) async {
        isLoading = true
        defer {
            isLoading = false
            hasLoadedOnce = true
        }
        errorMessage = nil
        lastUserId = userId

        do {
            let rules = try await recurringService.recurringRules(userId: userId)
            recurringRules = rules
            do {
                let skippedKeys = try await loadSkippedKeys(userId: userId, from: referenceDate, daysAhead: daysAhead)
                cachedSkippedKeys = skippedKeys
                upcomingBills = calculator.calculate(
                    rules: rules.filter(\.isActive),
                    from: referenceDate,
                    daysAhead: daysAhead,
                    skippedOccurrenceKeys: skippedKeys
                )
            } catch {
                if !cachedSkippedKeys.isEmpty || !upcomingBills.isEmpty {
                    upcomingBills = calculator.calculate(
                        rules: rules.filter(\.isActive),
                        from: referenceDate,
                        daysAhead: daysAhead,
                        skippedOccurrenceKeys: cachedSkippedKeys
                    )
                }
                errorMessage = Self.skippedStateMessage(from: error)
            }
            lastUpdatedAt = Date()
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
        }
    }

    public func ensureLoaded(
        userId: String,
        referenceDate: Date = Date(),
        daysAhead: Int = 30
    ) async {
        guard !(isLoading && lastUserId == userId) else { return }
        guard !hasLoadedOnce || lastUserId != userId else { return }
        await load(userId: userId, referenceDate: referenceDate, daysAhead: daysAhead)
    }

    // MARK: - CRUD

    public func createRule(userId: String, draft: RecurringRuleDraft) async -> Bool {
        guard !isMutating else { return false }

        let trimmedNote = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNote.isEmpty else {
            errorMessage = Strings.Bills.billNameRequired
            return false
        }
        guard draft.amount > 0 else {
            errorMessage = Strings.Expenses.amountMustBePositive
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        let rule = RecurringRule(
            id: draft.ruleId ?? UUID().uuidString,
            userId: userId,
            note: trimmedNote,
            amount: draft.amount,
            category: draft.category,
            categoryId: draft.categoryId,
            currency: draft.currency,
            frequency: draft.frequency,
            startDate: draft.startDate,
            isActive: draft.isActive,
            createdAt: Date()
        )

        do {
            try await recurringService.createRecurringRule(userId: userId, rule: rule)
            AnalyticsTracker.shared.track(.recurringRuleCreated(frequency: rule.frequency.rawValue))
            recurringRules.insert(rule, at: 0)
            await reloadBills(userId: userId)
            await onBillActionCompleted?()
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    public func updateRule(userId: String, ruleId: String, draft: RecurringRuleDraft) async -> Bool {
        guard !isMutating else { return false }
        guard let index = recurringRules.firstIndex(where: { $0.id == ruleId }) else {
            errorMessage = Strings.Bills.ruleNotFound
            return false
        }

        let trimmedNote = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNote.isEmpty else {
            errorMessage = Strings.Bills.billNameRequired
            return false
        }
        guard draft.amount > 0 else {
            errorMessage = Strings.Expenses.amountMustBePositive
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        let existing = recurringRules[index]
        let updated = RecurringRule(
            id: existing.id,
            userId: existing.userId,
            note: trimmedNote,
            amount: draft.amount,
            category: draft.category,
            categoryId: draft.categoryId,
            currency: draft.currency,
            frequency: draft.frequency,
            startDate: draft.startDate,
            isActive: draft.isActive,
            createdAt: existing.createdAt
        )

        do {
            try await recurringService.updateRecurringRule(userId: userId, rule: updated)
            recurringRules[index] = updated
            await reloadBills(userId: userId)
            await onBillActionCompleted?()
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    public func deleteRule(userId: String, ruleId: String) async -> Bool {
        guard !isMutating else { return false }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        do {
            try await recurringService.deleteRecurringRule(userId: userId, ruleId: ruleId)
            AnalyticsTracker.shared.track(.recurringRuleDeleted(ruleId: ruleId))
            recurringRules.removeAll { $0.id == ruleId }
            upcomingBills.removeAll { $0.recurringRuleId == ruleId }
            await onBillActionCompleted?()
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    public func toggleRuleActive(userId: String, ruleId: String) async -> Bool {
        guard !isMutating else { return false }
        guard let index = recurringRules.firstIndex(where: { $0.id == ruleId }) else { return false }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        let newActive = !recurringRules[index].isActive

        do {
            try await recurringService.setRecurringRuleActive(userId: userId, ruleId: ruleId, isActive: newActive)
            recurringRules[index] = RecurringRule(
                id: recurringRules[index].id,
                userId: recurringRules[index].userId,
                note: recurringRules[index].note,
                amount: recurringRules[index].amount,
                category: recurringRules[index].category,
                categoryId: recurringRules[index].categoryId,
                currency: recurringRules[index].currency,
                frequency: recurringRules[index].frequency,
                startDate: recurringRules[index].startDate,
                isActive: newActive,
                createdAt: recurringRules[index].createdAt
            )
            await reloadBills(userId: userId)
            await onBillActionCompleted?()
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    // MARK: - Bill Actions

    public func markBillPaid(bill: UpcomingBill, customAmount: Decimal? = nil) async {
        guard !isMutating, !lastUserId.isEmpty else { return }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        do {
            try await recurringService.markOccurrencePaid(userId: lastUserId, bill: bill, customAmount: customAmount)
            AnalyticsTracker.shared.track(.billMarkedPaid(ruleId: bill.recurringRuleId))
            await reloadBills(userId: lastUserId)
            await onBillActionCompleted?()
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
        }
    }

    public func skipBill(bill: UpcomingBill) async {
        guard !isMutating, !lastUserId.isEmpty else { return }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        do {
            try await recurringService.skipOccurrence(
                userId: lastUserId,
                recurringRuleId: bill.recurringRuleId,
                dueDate: bill.dueDate
            )
            AnalyticsTracker.shared.track(.billSkipped(ruleId: bill.recurringRuleId))
            await reloadBills(userId: lastUserId)
            await onBillActionCompleted?()
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
        }
    }

    // MARK: - Helpers

    public func applyCreatedRule(_ rule: RecurringRule) async {
        lastUserId = rule.userId
        recurringRules.removeAll { $0.id == rule.id }
        recurringRules.insert(rule, at: 0)
        await reloadBills(userId: rule.userId)
    }

    public func applyUpdatedRule(_ rule: RecurringRule) async {
        lastUserId = rule.userId
        if let index = recurringRules.firstIndex(where: { $0.id == rule.id }) {
            recurringRules[index] = rule
        } else {
            recurringRules.insert(rule, at: 0)
        }
        await reloadBills(userId: rule.userId)
    }

    public func applyDeletedRule(userId: String, ruleId: String) async {
        lastUserId = userId
        recurringRules.removeAll { $0.id == ruleId }
        upcomingBills.removeAll { $0.recurringRuleId == ruleId }
        await reloadBills(userId: userId)
    }

    private func reloadBills(userId: String, referenceDate: Date = Date(), daysAhead: Int = 30) async {
        do {
            let skippedKeys = try await loadSkippedKeys(userId: userId, from: referenceDate, daysAhead: daysAhead)
            cachedSkippedKeys = skippedKeys
            upcomingBills = calculator.calculate(
                rules: recurringRules.filter(\.isActive),
                from: referenceDate,
                daysAhead: daysAhead,
                skippedOccurrenceKeys: skippedKeys
            )
            lastUpdatedAt = Date()
        } catch {
            errorMessage = Self.skippedStateMessage(from: error)
        }
    }

    private func loadSkippedKeys(userId: String, from referenceDate: Date, daysAhead: Int) async throws -> Set<String> {
        guard let skipService = recurringService as? RecurringSkipService else { return [] }
        return try await skipService.skippedOccurrenceKeys(
            userId: userId,
            from: referenceDate,
            daysAhead: daysAhead
        )
    }

    private func monthlyEquivalent(amount: Decimal, frequency: RecurringFrequency) -> Decimal {
        switch frequency {
        case .daily: return amount * 30
        case .weekly: return amount * Decimal(string: "4.33")!
        case .monthly: return amount
        case .yearly: return amount / 12
        }
    }

    private static func userFacingMessage(from error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            let offlineCodes: Set<Int> = [
                NSURLErrorNotConnectedToInternet,
                NSURLErrorNetworkConnectionLost,
                NSURLErrorCannotFindHost,
                NSURLErrorCannotConnectToHost,
                NSURLErrorDNSLookupFailed,
                NSURLErrorTimedOut
            ]
            if offlineCodes.contains(nsError.code) {
                return "Couldn't update bills right now. Check your connection and try again."
            }
        }

        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }

        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedFallback = fallback.lowercased()
        if normalizedFallback.contains("offline")
            || normalizedFallback.contains("network")
            || normalizedFallback.contains("internet")
            || normalizedFallback.contains("connection") {
            return "Couldn't update bills right now. Check your connection and try again."
        }
        if !fallback.isEmpty,
           normalizedFallback != "the operation couldn’t be completed."
            && normalizedFallback != "the operation could not be completed." {
            return fallback
        }
        return "Couldn't update bills right now. Please try again."
    }

    private static func skippedStateMessage(from error: Error) -> String {
        let fallback = userFacingMessage(from: error)
        if fallback == "Couldn't update bills right now. Please try again." {
            return "Some skipped bill states couldn't refresh. Pull to retry."
        }
        if fallback == "Couldn't update bills right now. Check your connection and try again." {
            return "Some skipped bill states couldn't refresh. Check your connection and try again."
        }
        return fallback
    }
}
