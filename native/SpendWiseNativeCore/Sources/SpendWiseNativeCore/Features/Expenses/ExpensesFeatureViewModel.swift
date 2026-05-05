import Foundation
import Observation

@MainActor
@Observable
public final class ExpensesFeatureViewModel {
    public private(set) var month: String
    public private(set) var expenses: [Expense] = []
    public private(set) var recurringRules: [RecurringRule] = []
    public private(set) var summary: MonthlySummary = .empty
    public private(set) var upcomingBills: [UpcomingBill] = []

    private var isBatchingFilterUpdates = false

    public var filter: ExpensesFilter = .all {
        didSet { if !isBatchingFilterUpdates { applyFilter() } }
    }
    public var searchQuery: String = "" {
        didSet { if !isBatchingFilterUpdates { applyFilter() } }
    }
    public var minimumAmountText: String = "" {
        didSet { if !isBatchingFilterUpdates { applyFilter() } }
    }
    public var maximumAmountText: String = "" {
        didSet { if !isBatchingFilterUpdates { applyFilter() } }
    }
    public private(set) var filteredExpenses: [Expense] = []

    // MARK: - Layered Filters (used by progressive UI)

    public var typeFilter: ExpensesTypeFilter = .all {
        didSet {
            isBatchingFilterUpdates = true
            syncLegacyFilter()
            isBatchingFilterUpdates = false
            applyFilter()
        }
    }

    public var advancedFilter: AdvancedExpensesFilter = .empty {
        didSet {
            isBatchingFilterUpdates = true
            minimumAmountText = advancedFilter.minimumAmountText
            maximumAmountText = advancedFilter.maximumAmountText
            syncLegacyFilter()
            isBatchingFilterUpdates = false
            applyFilter()
        }
    }

    /// Sync the legacy `filter` property from the layered filters.
    private func syncLegacyFilter() {
        if let cat = advancedFilter.category {
            filter = .category(cat)
        } else if advancedFilter.recurringOnly {
            filter = .recurring
        } else {
            switch typeFilter {
            case .all: filter = .all
            case .expenses: filter = .expenses
            case .income: filter = .income
            }
        }
    }

    public func removeAdvancedFilter(id: String) {
        switch id {
        case "category": advancedFilter.category = nil
        case "recurring": advancedFilter.recurringOnly = false
        case "min": advancedFilter.minimumAmountText = ""
        case "max": advancedFilter.maximumAmountText = ""
        default: break
        }
    }

    public func clearAdvancedFilters() {
        advancedFilter = .empty
    }

    public private(set) var isLoading = false
    public private(set) var isMutating = false
    public private(set) var errorMessage: String?
    public private(set) var syncMessage: String?
    public private(set) var pendingOfflineMutations: Int = 0
    public private(set) var lastUpdatedAt: Date?

    public var hasActiveSearchFilters: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        parsedAmount(from: minimumAmountText) != nil ||
        parsedAmount(from: maximumAmountText) != nil
    }

    /// Whether any filter beyond the simple type switch is active.
    public var hasActiveFilters: Bool {
        hasActiveSearchFilters || advancedFilter.isActive
    }

    private let expensesService: ExpensesService
    private let recurringService: RecurringService
    private let upcomingBillsCalculator: UpcomingBillsCalculator
    private let calendar: Calendar
    private let offlineQueue: OfflineExpenseMutationQueue
    @ObservationIgnored private var loadRequestID = 0
    @ObservationIgnored private var activeLoadTask: Task<Void, Never>?
    @ObservationIgnored private var lastSuccessfulMonth: String?

    public init(
        month: String = MonthKeyFormatter.monthKey(for: Date()),
        expensesService: ExpensesService,
        recurringService: RecurringService,
        upcomingBillsCalculator: UpcomingBillsCalculator = UpcomingBillsCalculator(),
        calendar: Calendar = .current,
        offlineQueue: OfflineExpenseMutationQueue = .shared
    ) {
        self.month = month
        self.expensesService = expensesService
        self.recurringService = recurringService
        self.upcomingBillsCalculator = upcomingBillsCalculator
        self.calendar = calendar
        self.offlineQueue = offlineQueue
    }

    public func load(
        userId: String,
        month requestedMonth: String? = nil,
        referenceDate: Date = Date(),
        daysAhead: Int = 30
    ) async {
        activeLoadTask?.cancel()
        loadRequestID += 1
        let requestID = loadRequestID
        let previousSuccessfulMonth = lastSuccessfulMonth

        if let requestedMonth {
            month = requestedMonth
        }
        let didChangeMonth = previousSuccessfulMonth != nil && previousSuccessfulMonth != month

        isLoading = true
        errorMessage = nil
        syncMessage = nil

        let flushedOfflineChanges = await flushPendingMutations(userId: userId)
        let initialPendingCount = await offlineQueue.pendingCount(userId: userId)
        guard requestID == loadRequestID else { isLoading = false; return }
        pendingOfflineMutations = initialPendingCount
        if flushedOfflineChanges > 0 {
            syncMessage = "Synced \(flushedOfflineChanges) offline \(flushedOfflineChanges == 1 ? "change" : "changes")."
        }

        do {
            scheduleRecurringAutoPost(userId: userId, month: month)

            async let loadedExpenses = expensesService.expenses(userId: userId, month: month)
            async let loadedRules = recurringService.recurringRules(userId: userId)
            async let skippedKeys = loadSkippedOccurrenceKeys(
                userId: userId,
                start: referenceDate,
                daysAhead: daysAhead
            )

            let nextExpenses = try await loadedExpenses
            let nextRules = try await loadedRules
            let nextSkippedKeys = try await skippedKeys
            guard requestID == loadRequestID else { isLoading = false; return }

            let pendingMutations = await offlineQueue.pendingMutations(userId: userId)
            let mergedExpenses = applyOfflineMutations(
                pendingMutations,
                to: nextExpenses,
                month: month
            )

            expenses = sortByDateDescending(mergedExpenses.map(normalizeExpense))
            recurringRules = nextRules
            summary = ExpenseSummaryCalculator.summarize(expenses)
            upcomingBills = upcomingBillsCalculator.calculate(
                rules: nextRules,
                from: referenceDate,
                daysAhead: daysAhead,
                skippedOccurrenceKeys: nextSkippedKeys
            )
            applyFilter()
            lastSuccessfulMonth = month
            let refreshedPendingCount = await offlineQueue.pendingCount(userId: userId)
            guard requestID == loadRequestID else { isLoading = false; return }
            pendingOfflineMutations = refreshedPendingCount
            lastUpdatedAt = Date()
            isLoading = false
            if pendingOfflineMutations > 0 {
                syncMessage = "\(pendingOfflineMutations) offline \(pendingOfflineMutations == 1 ? "change is" : "changes are") waiting for connection."
            }
        } catch {
            guard requestID == loadRequestID else { isLoading = false; return }
            isLoading = false
            if isLikelyOfflineError(error) {
                let pendingMutations = await offlineQueue.pendingMutations(userId: userId)
                if !pendingMutations.isEmpty {
                    let mergedExpenses = applyOfflineMutations(
                        pendingMutations,
                        to: didChangeMonth ? [] : expenses,
                        month: month
                    )
                    expenses = sortByDateDescending(mergedExpenses.map(normalizeExpense))
                    summary = ExpenseSummaryCalculator.summarize(expenses)
                    applyFilter()
                } else if didChangeMonth {
                    clearMonthScopedState()
                }

                let refreshedPendingCount = await offlineQueue.pendingCount(userId: userId)
                guard requestID == loadRequestID else { return }
                pendingOfflineMutations = refreshedPendingCount
                if pendingOfflineMutations > 0 {
                    syncMessage = "\(pendingOfflineMutations) offline \(pendingOfflineMutations == 1 ? "change is" : "changes are") waiting for connection."
                }
                errorMessage = "You're offline. New entries save locally and sync when connection returns."
            } else {
                if didChangeMonth {
                    clearMonthScopedState()
                }
                errorMessage = Self.userFacingMessage(from: error)
            }
        }
    }

    private func scheduleRecurringAutoPost(userId: String, month: String) {
        let service = recurringService
        Task(priority: .utility) {
            do {
                try await service.autoPost(userId: userId, month: month)
            } catch {
                // Non-critical sync should not block opening the activity feed.
            }
        }
    }

    public func moveToPreviousMonth() {
        if let previous = MonthKeyNavigator.previousMonth(from: month, calendar: calendar) {
            month = previous
        }
    }

    public func moveToNextMonth() {
        if let next = MonthKeyNavigator.nextMonth(from: month, calendar: calendar) {
            month = next
        }
    }

    public func addExpense(userId: String, draft: ExpenseDraft) async -> Bool {
        guard !isMutating else { return false }
        guard draft.amount > .zero else {
            errorMessage = Strings.Expenses.amountMustBePositive
            return false
        }
        guard !draft.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = Strings.Expenses.categoryRequired
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        let id = UUID().uuidString
        let normalizedDate = calendar.startOfDay(for: draft.date)
        let trimmedMerchant = draft.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let expense = Expense(
            id: id,
            userId: userId,
            note: draft.note.trimmingCharacters(in: .whitespacesAndNewlines),
            merchant: trimmedMerchant.isEmpty ? nil : trimmedMerchant,
            category: draft.category.trimmingCharacters(in: .whitespacesAndNewlines),
            categoryId: draft.categoryId,
            amount: draft.amount,
            amountHome: draft.amountHome,
            exchangeRate: draft.exchangeRate,
            currency: draft.currency,
            date: normalizedDate,
            month: MonthKeyFormatter.monthKey(for: normalizedDate, calendar: calendar),
            type: draft.type,
            isRecurring: draft.isRecurring,
            isAvoidable: draft.isAvoidable,
            recurringId: draft.recurringId,
            recurringOccurrenceKey: draft.recurringOccurrenceKey
        )
        mergeOrAppend(expense)
        ExpenseMutationCenter.post(.added(expense))

        do {
            try await retryWithBackoff { [expensesService] in
                try await expensesService.addExpense(expense)
            }
            AnalyticsTracker.shared.track(.expenseAdded(
                amount: expense.amount,
                category: expense.category,
                currency: expense.currency,
                isRecurring: expense.isRecurring,
                isAvoidable: expense.isAvoidable
            ))
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            syncMessage = pendingOfflineMutations > 0
                ? "\(pendingOfflineMutations) offline \(pendingOfflineMutations == 1 ? "change is" : "changes are") waiting for connection."
                : nil
            lastUpdatedAt = Date()
            return true
        } catch {
            guard isLikelyOfflineError(error) else {
                removeExpenseIfNeeded(id: expense.id)
                ExpenseMutationCenter.post(.deleted(expense))
                errorMessage = Self.userFacingMessage(from: error)
                return false
            }

            await offlineQueue.enqueue(
                OfflineExpenseMutation(
                    userId: userId,
                    month: expense.month ?? month,
                    type: .add,
                    expense: expense
                )
            )
            mergeOrAppend(expense)
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            syncMessage = Strings.Sync.savedOffline
            lastUpdatedAt = Date()
            return true
        }
    }

    public func updateExpense(userId: String, expenseId: String, patch: ExpensePatch) async -> Bool {
        guard !isMutating else { return false }
        guard let existing = expenses.first(where: { $0.id == expenseId }) else {
            errorMessage = Strings.Expenses.expenseNotFound
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        let updatedDate = patch.date.map { calendar.startOfDay(for: $0) } ?? existing.date
        let updatedRecurringId: String?
        if let patchRecurringId = patch.recurringId {
            updatedRecurringId = patchRecurringId
        } else if patch.isRecurring == false {
            updatedRecurringId = nil
        } else {
            updatedRecurringId = existing.recurringId
        }
        let updated = Expense(
            id: existing.id,
            userId: existing.userId,
            note: patch.note ?? existing.note,
            merchant: patch.merchant ?? existing.merchant,
            category: patch.category ?? existing.category,
            categoryId: patch.categoryId ?? existing.categoryId,
            amount: patch.amount ?? existing.amount,
            amountHome: patch.amountHome ?? existing.amountHome,
            exchangeRate: patch.exchangeRate ?? existing.exchangeRate,
            currency: patch.currency ?? existing.currency,
            date: updatedDate,
            month: MonthKeyFormatter.monthKey(for: updatedDate, calendar: calendar),
            type: patch.type ?? existing.type,
            isRecurring: patch.isRecurring ?? existing.isRecurring,
            isAvoidable: patch.isAvoidable ?? existing.isAvoidable,
            recurringId: updatedRecurringId,
            recurringOccurrenceKey: patch.recurringOccurrenceKey ?? existing.recurringOccurrenceKey
        )
        removeExpenseIfNeeded(id: expenseId)
        mergeOrAppend(updated)
        ExpenseMutationCenter.post(.updated(previous: existing, current: updated))

        do {
            try await retryWithBackoff { [expensesService] in
                try await expensesService.updateExpense(updated)
            }
            AnalyticsTracker.shared.track(.expenseUpdated(expenseId: updated.id, category: updated.category))
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            syncMessage = pendingOfflineMutations > 0
                ? "\(pendingOfflineMutations) offline \(pendingOfflineMutations == 1 ? "change is" : "changes are") waiting for connection."
                : nil
            lastUpdatedAt = Date()
            return true
        } catch {
            guard isLikelyOfflineError(error) else {
                removeExpenseIfNeeded(id: updated.id)
                mergeOrAppend(existing)
                ExpenseMutationCenter.post(.updated(previous: updated, current: existing))
                errorMessage = Self.userFacingMessage(from: error)
                return false
            }

            await offlineQueue.enqueue(
                OfflineExpenseMutation(
                    userId: userId,
                    month: updated.month ?? month,
                    type: .update,
                    expense: updated
                )
            )
            removeExpenseIfNeeded(id: expenseId)
            mergeOrAppend(updated)
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            syncMessage = Strings.Sync.updateSavedOffline
            lastUpdatedAt = Date()
            return true
        }
    }

    public func deleteExpense(userId: String, expenseId: String) async -> Bool {
        guard !isMutating else { return false }
        guard let existing = expenses.first(where: { $0.id == expenseId }) else {
            errorMessage = Strings.Expenses.expenseNotFound
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil
        removeExpenseIfNeeded(id: expenseId)
        ExpenseMutationCenter.post(.deleted(existing))

        do {
            try await retryWithBackoff { [expensesService] in
                try await expensesService.deleteExpense(userId: userId, expenseId: expenseId, month: month)
            }
            AnalyticsTracker.shared.track(.expenseDeleted(expenseId: expenseId))
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            syncMessage = pendingOfflineMutations > 0
                ? "\(pendingOfflineMutations) offline \(pendingOfflineMutations == 1 ? "change is" : "changes are") waiting for connection."
                : nil
            lastUpdatedAt = Date()
            return true
        } catch {
            guard isLikelyOfflineError(error) else {
                mergeOrAppend(existing)
                ExpenseMutationCenter.post(.added(existing))
                errorMessage = Self.userFacingMessage(from: error)
                return false
            }

            await offlineQueue.enqueue(
                OfflineExpenseMutation(
                    userId: userId,
                    month: month,
                    type: .delete,
                    expenseId: expenseId
                )
            )
            removeExpenseIfNeeded(id: expenseId)
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            syncMessage = Strings.Sync.deleteSavedOffline
            lastUpdatedAt = Date()
            return true
        }
    }

    public func deleteRecurringRule(userId: String, ruleId: String) async -> Bool {
        guard !isMutating else { return false }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        do {
            try await recurringService.deleteRecurringRule(userId: userId, ruleId: ruleId)
            recurringRules.removeAll { $0.id == ruleId }
            expenses.removeAll { $0.recurringId == ruleId }
            recalculateDerivedState()
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    private func mergeOrAppend(_ expense: Expense) {
        let normalized = normalizeExpense(expense)
        guard normalized.month == month else {
            recalculateDerivedState()
            return
        }

        // Maintain date-descending order incrementally: O(log n) position find + single insert/move
        // instead of a full O(n log n) re-sort on every mutation. Invariant: `expenses` is always
        // sorted descending after this method returns, so `recalculateDerivedState` can skip resort.
        if let existingIndex = expenses.firstIndex(where: { $0.id == normalized.id }) {
            let existing = expenses[existingIndex]
            if existing.date == normalized.date {
                // Order unchanged; in-place replace.
                expenses[existingIndex] = normalized
            } else {
                // Date changed; remove and reinsert at the correct position.
                expenses.remove(at: existingIndex)
                insertSorted(normalized)
            }
        } else {
            insertSorted(normalized)
        }
        recalculateDerivedState()
    }

    private func removeExpenseIfNeeded(id: String) {
        if let index = expenses.firstIndex(where: { $0.id == id }) {
            expenses.remove(at: index)
            recalculateDerivedState()
        }
    }

    /// Binary-search insert that preserves date-descending order (tie-break by `id` descending
    /// to match `sortByDateDescending`).
    private func insertSorted(_ expense: Expense) {
        var lo = 0
        var hi = expenses.count
        while lo < hi {
            let mid = (lo + hi) / 2
            let pivot = expenses[mid]
            // Descending: new element goes before pivot if its key is "greater".
            let newIsGreater: Bool
            if expense.date == pivot.date {
                newIsGreater = expense.id > pivot.id
            } else {
                newIsGreater = expense.date > pivot.date
            }
            if newIsGreater {
                hi = mid
            } else {
                lo = mid + 1
            }
        }
        expenses.insert(expense, at: lo)
    }

    private func recalculateDerivedState() {
        // `expenses` is kept sorted incrementally by `mergeOrAppend` / `insertSorted`, so we
        // avoid the O(n log n) full sort on every mutation.
        summary = ExpenseSummaryCalculator.summarize(expenses)
        applyFilter()
    }

    private func clearMonthScopedState() {
        expenses = []
        summary = .empty
        filteredExpenses = []
        upcomingBills = []
    }

    private func applyFilter() {
        let minimumAmount = parsedAmount(from: minimumAmountText)
        let maximumAmount = parsedAmount(from: maximumAmountText)

        filteredExpenses = expenses.filter { expense in
            matchesPrimaryFilter(expense)
            && MerchantNormalizer.matchesSearch(searchQuery, expense: expense, calendar: calendar)
            && matchesAmountFilter(expense, minimumAmount: minimumAmount, maximumAmount: maximumAmount)
        }
    }

    public func clearSearchFilters() {
        searchQuery = ""
        minimumAmountText = ""
        maximumAmountText = ""
    }

    private func normalizeExpense(_ expense: Expense) -> Expense {
        let normalizedDate = calendar.startOfDay(for: expense.date)
        return Expense(
            id: expense.id,
            userId: expense.userId,
            note: expense.note,
            merchant: expense.merchant,
            category: expense.category,
            categoryId: expense.categoryId,
            amount: expense.amount,
            amountHome: expense.amountHome,
            exchangeRate: expense.exchangeRate,
            currency: expense.currency,
            date: normalizedDate,
            month: expense.month ?? MonthKeyFormatter.monthKey(for: normalizedDate, calendar: calendar),
            type: expense.type,
            isRecurring: expense.isRecurring,
            isAvoidable: expense.isAvoidable,
            recurringId: expense.recurringId,
            recurringOccurrenceKey: expense.recurringOccurrenceKey
        )
    }

    private func sortByDateDescending(_ items: [Expense]) -> [Expense] {
        items.sorted { lhs, rhs in
            if lhs.date == rhs.date {
                return lhs.id > rhs.id
            }
            return lhs.date > rhs.date
        }
    }

    private func loadSkippedOccurrenceKeys(
        userId: String,
        start: Date,
        daysAhead: Int
    ) async throws -> Set<String> {
        guard daysAhead > 0 else { return [] }
        guard let skipService = recurringService as? RecurringSkipService else { return [] }
        return try await skipService.skippedOccurrenceKeys(
            userId: userId,
            from: calendar.startOfDay(for: start),
            daysAhead: daysAhead
        )
    }

    private static func userFacingMessage(from error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return Strings.Sync.offlineNotice
            case NSURLErrorTimedOut:
                return "Request timed out. Please try again."
            default:
                return "Network error. Check your connection and try again."
            }
        }
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }
        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallback.isEmpty {
            return fallback
        }
        return "Something went wrong. Please try again."
    }

    private func matchesPrimaryFilter(_ expense: Expense) -> Bool {
        switch filter {
        case .all:
            return true
        case .recurring:
            return expense.isRecurring
        case .expenses:
            return expense.type == .expense
        case .income:
            return expense.type == .income
        case .category(let category):
            // Compare using the same canonical key that the filter sheet stores
            // (e.g. "system_food") against the canonical key for the expense.
            let filterKey = category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let expenseKey = CategoryResolver.key(for: expense)
            return expenseKey == filterKey
        }
    }

    private func matchesAmountFilter(_ expense: Expense, minimumAmount: Decimal?, maximumAmount: Decimal?) -> Bool {
        if let minimumAmount, expense.amount < minimumAmount {
            return false
        }
        if let maximumAmount, expense.amount > maximumAmount {
            return false
        }
        return true
    }

    private func parsedAmount(from text: String) -> Decimal? {
        let cleaned = text
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return Decimal(string: cleaned)
    }

    private func flushPendingMutations(userId: String) async -> Int {
        let pending = await offlineQueue.pendingMutations(userId: userId)
        guard !pending.isEmpty else { return 0 }

        var flushedIds: [String] = []

        for mutation in pending {
            do {
                switch mutation.type {
                case .add:
                    guard let expense = mutation.expense else { continue }
                    try await retryWithBackoff { [expensesService] in
                        try await expensesService.addExpense(expense)
                    }
                case .update:
                    guard let expense = mutation.expense else { continue }
                    try await retryWithBackoff { [expensesService] in
                        try await expensesService.updateExpense(expense)
                    }
                case .delete:
                    guard let expenseId = mutation.expenseId else { continue }
                    try await retryWithBackoff { [expensesService] in
                        try await expensesService.deleteExpense(
                            userId: mutation.userId,
                            expenseId: expenseId,
                            month: mutation.month
                        )
                    }
                }
                flushedIds.append(mutation.id)
            } catch {
                if isLikelyOfflineError(error) {
                    break
                }
                // Keep the failed mutation in the queue to avoid data loss.
                break
            }
        }

        if !flushedIds.isEmpty {
            await offlineQueue.remove(ids: flushedIds)
        }
        return flushedIds.count
    }

    private func applyOfflineMutations(
        _ mutations: [OfflineExpenseMutation],
        to baseExpenses: [Expense],
        month: String
    ) -> [Expense] {
        var merged: [String: Expense] = [:]
        for expense in baseExpenses {
            let normalized = normalizeExpense(expense)
            merged[normalized.id] = normalized
        }

        for mutation in mutations.sorted(by: { $0.createdAt < $1.createdAt }) {
            guard mutation.month == month else { continue }
            switch mutation.type {
            case .add, .update:
                guard let expense = mutation.expense else { continue }
                let normalized = normalizeExpense(expense)
                if normalized.month == month {
                    merged[normalized.id] = normalized
                } else {
                    merged.removeValue(forKey: normalized.id)
                }
            case .delete:
                guard let expenseId = mutation.expenseId else { continue }
                merged.removeValue(forKey: expenseId)
            }
        }

        return Array(merged.values)
    }

    private func isLikelyOfflineError(_ error: Error) -> Bool {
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
                return true
            }
        }

        let message = nsError.localizedDescription.lowercased()
        return message.contains("offline")
            || message.contains("network")
            || message.contains("internet")
            || message.contains("connection")
    }
}
