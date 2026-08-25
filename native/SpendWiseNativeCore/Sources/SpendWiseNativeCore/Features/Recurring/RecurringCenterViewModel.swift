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
    //
    // SYNC HONESTY: every write lands in the local state FIRST — the screen
    // updates instantly — then confirms over the network behind the shared
    // "Syncing…" strip. On failure the change rolls back and `errorMessage`
    // says so. Nothing here ever makes the user watch a spinner to see
    // their own edit.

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

        // Land it now — bills recalculate from cached skip state, no await.
        recurringRules.insert(rule, at: 0)
        recalculateBillsLocally()
        AnalyticsTracker.shared.track(.recurringRuleCreated(frequency: rule.frequency.rawValue))

        // Confirm behind the strip; roll back if the network says no.
        // AWAITED, NOT DETACHED — see SavingsGoalViewModel. The Bool
        // this method returns is read by callers as "saved", so it
        // must not be produced before the write lands.
        do {
            try await SyncStatusCenter.shared.track {
                try await recurringService.createRecurringRule(userId: userId, rule: rule)
            }
            await onBillActionCompleted?()
            return true
        } catch {
            recurringRules.removeAll { $0.id == rule.id }
            await reloadBills(userId: userId)
            errorMessage = Self.userFacingMessage(from: error)
            await onBillActionCompleted?()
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

        recurringRules[index] = updated
        recalculateBillsLocally()

        // AWAITED, NOT DETACHED — see SavingsGoalViewModel. The Bool
        // this method returns is read by callers as "saved", so it
        // must not be produced before the write lands.
        do {
            try await SyncStatusCenter.shared.track {
                try await recurringService.updateRecurringRule(userId: userId, rule: updated)
            }
            await onBillActionCompleted?()
            return true
        } catch {
            if let currentIndex = recurringRules.firstIndex(where: { $0.id == ruleId }) {
                recurringRules[currentIndex] = existing
            }
            await reloadBills(userId: userId)
            errorMessage = Self.userFacingMessage(from: error)
            await onBillActionCompleted?()
            return false
        }
    }

    public func deleteRule(userId: String, ruleId: String) async -> Bool {
        guard !isMutating else { return false }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        guard let index = recurringRules.firstIndex(where: { $0.id == ruleId }) else { return false }
        let removed = recurringRules[index]

        recurringRules.remove(at: index)
        upcomingBills.removeAll { $0.recurringRuleId == ruleId }
        AnalyticsTracker.shared.track(.recurringRuleDeleted(ruleId: ruleId))

        // AWAITED, NOT DETACHED — see SavingsGoalViewModel. The Bool
        // this method returns is read by callers as "saved", so it
        // must not be produced before the write lands.
        do {
            try await SyncStatusCenter.shared.track {
                try await recurringService.deleteRecurringRule(userId: userId, ruleId: ruleId)
            }
            await onBillActionCompleted?()
            return true
        } catch {
            let insertAt = min(index, recurringRules.count)
            recurringRules.insert(removed, at: insertAt)
            await reloadBills(userId: userId)
            errorMessage = Self.userFacingMessage(from: error)
            await onBillActionCompleted?()
            return false
        }
    }

    public func toggleRuleActive(userId: String, ruleId: String) async -> Bool {
        guard !isMutating else { return false }
        guard let index = recurringRules.firstIndex(where: { $0.id == ruleId }) else { return false }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        let previous = recurringRules[index]
        let newActive = !previous.isActive

        recurringRules[index] = RecurringRule(
            id: previous.id,
            userId: previous.userId,
            note: previous.note,
            amount: previous.amount,
            category: previous.category,
            categoryId: previous.categoryId,
            currency: previous.currency,
            frequency: previous.frequency,
            startDate: previous.startDate,
            isActive: newActive,
            createdAt: previous.createdAt
        )
        recalculateBillsLocally()

        // AWAITED, NOT DETACHED — see SavingsGoalViewModel. The Bool
        // this method returns is read by callers as "saved", so it
        // must not be produced before the write lands.
        do {
            try await SyncStatusCenter.shared.track {
                try await recurringService.setRecurringRuleActive(userId: userId, ruleId: ruleId, isActive: newActive)
            }
            await onBillActionCompleted?()
            return true
        } catch {
            if let currentIndex = recurringRules.firstIndex(where: { $0.id == ruleId }) {
                recurringRules[currentIndex] = previous
            }
            await reloadBills(userId: userId)
            errorMessage = Self.userFacingMessage(from: error)
            await onBillActionCompleted?()
            return false
        }
    }

    // MARK: - Bill Actions

    public func markBillPaid(bill: UpcomingBill, customAmount: Decimal? = nil) async {
        guard !isMutating, !lastUserId.isEmpty else { return }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil
        let userId = lastUserId

        // The bill disappears from "upcoming" the moment it's paid.
        upcomingBills.removeAll {
            $0.recurringRuleId == bill.recurringRuleId && $0.dueDate == bill.dueDate
        }
        AnalyticsTracker.shared.track(.billMarkedPaid(ruleId: bill.recurringRuleId))

        Task { [recurringService] in
            do {
                try await SyncStatusCenter.shared.track {
                    try await recurringService.markOccurrencePaid(userId: userId, bill: bill, customAmount: customAmount)
                }
                await reloadBills(userId: userId)
            } catch {
                await reloadBills(userId: userId)
                errorMessage = Self.userFacingMessage(from: error)
            }
            await onBillActionCompleted?()
        }
    }

    public func skipBill(bill: UpcomingBill) async {
        guard !isMutating, !lastUserId.isEmpty else { return }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil
        let userId = lastUserId

        upcomingBills.removeAll {
            $0.recurringRuleId == bill.recurringRuleId && $0.dueDate == bill.dueDate
        }
        AnalyticsTracker.shared.track(.billSkipped(ruleId: bill.recurringRuleId))

        Task { [recurringService] in
            do {
                try await SyncStatusCenter.shared.track {
                    try await recurringService.skipOccurrence(
                        userId: userId,
                        recurringRuleId: bill.recurringRuleId,
                        dueDate: bill.dueDate
                    )
                }
                await reloadBills(userId: userId)
            } catch {
                await reloadBills(userId: userId)
                errorMessage = Self.userFacingMessage(from: error)
            }
            await onBillActionCompleted?()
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

    /// Synchronous bill recalculation from cached skip state — the instant
    /// half of an optimistic write. The background confirm still calls
    /// `reloadBills` for server truth.
    private func recalculateBillsLocally(referenceDate: Date = Date(), daysAhead: Int = 30) {
        upcomingBills = calculator.calculate(
            rules: recurringRules.filter(\.isActive),
            from: referenceDate,
            daysAhead: daysAhead,
            skippedOccurrenceKeys: cachedSkippedKeys
        )
        lastUpdatedAt = Date()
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
                return "Bills are showing saved data. Pull to refresh when you're back online."
            }
        }

        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }

        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedFallback = fallback.lowercased()
        // Status codes, not English words — `localizedDescription` is
        // localized, so the old substring check stopped recognising
        // connectivity failures on any non-English device.
        if BackendFailureClassifier.isTransient(error) {
            return "Bills are showing saved data. Pull to refresh when you're back online."
        }
        if !fallback.isEmpty,
           normalizedFallback != "the operation couldn’t be completed."
            && normalizedFallback != "the operation could not be completed." {
            return fallback
        }
        return "Bills are showing saved data. Try again in a moment."
    }

    private static func skippedStateMessage(from error: Error) -> String {
        let fallback = userFacingMessage(from: error)
        if fallback == "Bills are showing saved data. Try again in a moment." {
            return "Bills are showing saved data. Skipped months will refresh with the next update."
        }
        if fallback == "Bills are showing saved data. Pull to refresh when you're back online." {
            return Strings.Sync.recurringSyncFailed
        }
        return fallback
    }
}
