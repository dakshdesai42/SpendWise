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

    /// The user's home currency, set by the host from their profile.
    ///
    /// Only consulted when a month contains MORE than one currency — a
    /// single-currency month is summed exactly as recorded, so an unset value
    /// here can never corrupt the common case. See
    /// `ExpenseSummaryCalculator` for the rule.
    public var homeCurrency: String = "USD" {
        didSet {
            guard homeCurrency != oldValue, !expenses.isEmpty else { return }
            summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: homeCurrency)
        }
    }

    /// Set when the live feed drops. Deliberately NOT `errorMessage`: losing
    /// the listener degrades the screen to pull-to-refresh, which is where it
    /// was before, and is not worth an error banner over real content.
    public private(set) var liveErrorMessage: String?
    /// True while the displayed month is backed by a live listener.
    public var isLive: Bool { liveSubscription != nil }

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
    public private(set) var filteredExpenses: [Expense] = [] {
        didSet { rebuildDaySections() }
    }

    /// Day-bucketed sections for the list, rebuilt ONCE when the filtered set
    /// changes — not re-grouped on every SwiftUI body pass. On a long history
    /// that per-render regroup was a real scroll cost.
    public private(set) var daySections: [ExpenseDaySection] = []

    public struct ExpenseDaySection: Identifiable, Equatable {
        public let key: String
        public let expenses: [Expense]
        public var id: String { key }
    }

    private static let daySectionFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEEE, MMM d"; return f
    }()
    private static let daySectionYearFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEEE, MMM d, yyyy"; return f
    }()

    private func rebuildDaySections() {
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: Date())
        var groups: [String: [Expense]] = [:]
        var order: [String] = []
        for expense in filteredExpenses {
            let key: String
            if calendar.isDateInToday(expense.date) {
                key = "Today"
            } else if calendar.isDateInYesterday(expense.date) {
                key = "Yesterday"
            } else if calendar.component(.year, from: expense.date) == currentYear {
                key = Self.daySectionFormatter.string(from: expense.date)
            } else {
                key = Self.daySectionYearFormatter.string(from: expense.date)
            }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(expense)
        }
        daySections = order.map { ExpenseDaySection(key: $0, expenses: groups[$0] ?? []) }
    }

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
    public private(set) var pendingOfflineMutations: Int = 0 {
        didSet {
            // One source of truth: the shared strip at the app root shows
            // queued-change state; no tab draws its own.
            SyncStatusCenter.shared.reportPendingOffline(pendingOfflineMutations)
        }
    }
    public private(set) var lastUpdatedAt: Date?

    /// True while a search whose date range falls outside the displayed month is
    /// fetching the extra month(s) from the backend.
    public private(set) var isSearchingOtherMonths = false
    /// True when the active search targets one or more months beyond the displayed
    /// month (regardless of whether those months have finished loading).
    public private(set) var searchSpansOtherMonths = false
    /// How many months beyond the displayed month are currently merged into the
    /// search results.
    public private(set) var otherMonthsInResults: Int = 0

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
    /// How many months before/after the search reference date a cross-month fetch
    /// is allowed to reach. Bounds unbounded ranges like "before March" so a single
    /// query can never trigger an unbounded sweep of the backend.
    private let maxCrossMonthLookback: Int
    private let maxCrossMonthLookahead: Int
    @ObservationIgnored private var loadRequestID = 0
    @ObservationIgnored private var activeLoadTask: Task<Void, Never>?
    @ObservationIgnored private var lastSuccessfulMonth: String?
    @ObservationIgnored private var searchReferenceDate = Date()
    /// User id captured on the most recent `load`, so background search fetches can
    /// run without the caller threading it through `searchQuery` changes.
    @ObservationIgnored private var currentUserId: String?
    /// Expenses fetched for months other than the displayed one, keyed by month
    /// key. Populated lazily by cross-month searches and cleared on every `load`.
    @ObservationIgnored private var crossMonthCache: [String: [Expense]] = [:]
    /// Insertion order of cached months, for LRU-style eviction so a long
    /// session of date searches can't accumulate unbounded months in memory.
    @ObservationIgnored private var crossMonthCacheOrder: [String] = []
    /// Most months of out-of-view expenses kept resident at once.
    private let maxCachedCrossMonths = 6
    @ObservationIgnored private var crossMonthFetchTask: Task<Void, Never>?
    @ObservationIgnored private var crossMonthRequestID = 0

    // MARK: Live feed
    //
    // When the service supports it, the displayed month stays current without
    // pull-to-refresh — a second device, or a Plaid bank import writing
    // straight into `users/{uid}/expenses`, now shows up on its own. Services
    // that don't implement `observeExpenses` return nil and the screen keeps
    // its existing one-shot behaviour.
    @ObservationIgnored private var liveSubscription: LiveSubscription?
    /// userId + month currently observed, so re-entering the same month is a
    /// no-op and switching months tears the old listener down first.
    @ObservationIgnored private var liveKey: String?
    @ObservationIgnored private var liveApplyTask: Task<Void, Never>?
    /// The newest snapshot waiting to be merged. Merging has to await the
    /// offline queue, so bursts collapse to "apply the latest" rather than
    /// queueing one merge per delivery.
    @ObservationIgnored private var latestLiveExpenses: [Expense]?

    public init(
        month: String = MonthKeyFormatter.monthKey(for: Date()),
        expensesService: ExpensesService,
        recurringService: RecurringService,
        upcomingBillsCalculator: UpcomingBillsCalculator = UpcomingBillsCalculator(),
        calendar: Calendar = .current,
        offlineQueue: OfflineExpenseMutationQueue,
        maxCrossMonthLookback: Int = 24,
        maxCrossMonthLookahead: Int = 12
    ) {
        self.month = month
        self.expensesService = expensesService
        self.recurringService = recurringService
        self.upcomingBillsCalculator = upcomingBillsCalculator
        self.calendar = calendar
        self.offlineQueue = offlineQueue
        self.maxCrossMonthLookback = max(0, maxCrossMonthLookback)
        self.maxCrossMonthLookahead = max(0, maxCrossMonthLookahead)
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
        searchReferenceDate = referenceDate
        currentUserId = userId
        // A fresh load (or month switch) invalidates any cross-month results we
        // cached for an earlier displayed month; drop them and let `applyFilter`
        // re-fetch on demand for the current query.
        crossMonthCache.removeAll()
        crossMonthCacheOrder.removeAll()
        resetCrossMonthSearchState()
        let didChangeMonth = previousSuccessfulMonth != nil && previousSuccessfulMonth != month

        isLoading = true
        errorMessage = nil
        syncMessage = nil

        let flushedOfflineChanges = await flushPendingMutations(userId: userId)
        let initialPendingCount = await offlineQueue.pendingCount(userId: userId)
        guard requestID == loadRequestID else { isLoading = false; return }
        pendingOfflineMutations = initialPendingCount
        if flushedOfflineChanges > 0 {
            syncMessage = Strings.Sync.synced(flushedOfflineChanges)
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
            summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: homeCurrency)
            upcomingBills = upcomingBillsCalculator.calculate(
                rules: nextRules,
                from: referenceDate,
                daysAhead: daysAhead,
                skippedOccurrenceKeys: nextSkippedKeys
            )
            applyFilter()
            lastSuccessfulMonth = month
            // Hand the month over to the live feed once a real load has
            // succeeded. Doing it here rather than at the call site means
            // every existing caller — first appear, month switch, manual
            // refresh — gets it for free, and services without a live feed
            // are unaffected.
            startLiveUpdates(userId: userId, month: month)
            let refreshedPendingCount = await offlineQueue.pendingCount(userId: userId)
            guard requestID == loadRequestID else { isLoading = false; return }
            pendingOfflineMutations = refreshedPendingCount
            lastUpdatedAt = Date()
            isLoading = false
            if pendingOfflineMutations > 0 {
                syncMessage = Strings.Sync.pendingChanges(pendingOfflineMutations)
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
                    summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: homeCurrency)
                    applyFilter()
                } else if didChangeMonth {
                    clearMonthScopedState()
                }

                let refreshedPendingCount = await offlineQueue.pendingCount(userId: userId)
                guard requestID == loadRequestID else { return }
                pendingOfflineMutations = refreshedPendingCount
                if pendingOfflineMutations > 0 {
                    syncMessage = Strings.Sync.pendingChanges(pendingOfflineMutations)
                }
                errorMessage = Strings.Sync.offlineNotice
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

        // A draft carrying an idempotency key may be submitted more than once
        // (see ExpenseDraft.idempotencyKey). Firestore writes go to
        // `.document(expense.id).setData(...)`, so reusing the key as the id
        // makes a repeat submission OVERWRITE the same document instead of
        // minting a second expense. Everything composed in-app is submitted
        // exactly once and keeps a fresh UUID.
        let id = draft.idempotencyKey ?? UUID().uuidString
        let normalizedDate = calendar.startOfDay(for: draft.date)
        let cleanedMerchant = MerchantCleanup.cleanedDisplayName(for: draft.merchant)
        let expense = Expense(
            id: id,
            userId: userId,
            note: draft.note.trimmingCharacters(in: .whitespacesAndNewlines),
            merchant: cleanedMerchant.isEmpty ? nil : cleanedMerchant,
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
            recurringOccurrenceKey: draft.recurringOccurrenceKey,
            revision: 1
        ).withResolvedMerchantIdentity()
        mergeOrAppend(expense)
        ExpenseMutationCenter.post(.added(expense))

        do {
            try await retryWithBackoff { [expensesService] in
                try await expensesService.addExpense(expense)
            }
            AnalyticsTracker.shared.track(.expenseAdded(
                category: expense.category,
                currency: expense.currency,
                isRecurring: expense.isRecurring,
                isAvoidable: expense.isAvoidable
            ))
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            syncMessage = pendingOfflineMutations > 0
                ? Strings.Sync.pendingChanges(pendingOfflineMutations)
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

            let enqueueResult = await offlineQueue.enqueue(
                OfflineExpenseMutation(
                    userId: userId,
                    month: expense.month ?? month,
                    type: .add,
                    expense: expense
                )
            )
            guard enqueueResult.isAccepted else {
                removeExpenseIfNeeded(id: expense.id)
                ExpenseMutationCenter.post(.deleted(expense))
                errorMessage = Strings.Sync.offlineQueueRejected
                return false
            }
            mergeOrAppend(expense)
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            applyOfflineEnqueueResult(enqueueResult, durableMessage: Strings.Sync.savedOffline)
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
        // The occurrence key is the expense's claim on one bill occurrence.
        // It follows the recurring link: detached expenses must not keep a
        // stale claim, or a future occurrence would be silently swallowed.
        let updatedOccurrenceKey: String?
        if patch.isRecurring == false || updatedRecurringId == nil {
            updatedOccurrenceKey = nil
        } else {
            updatedOccurrenceKey = patch.recurringOccurrenceKey ?? existing.recurringOccurrenceKey
        }
        let previousMonth = existing.month
            ?? MonthKeyFormatter.monthKey(for: existing.date, calendar: calendar)
        let updated = Expense(
            id: existing.id,
            userId: existing.userId,
            note: patch.note ?? existing.note,
            merchant: Self.updatedMerchant(from: patch.merchant, existing: existing.merchant),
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
            recurringOccurrenceKey: updatedOccurrenceKey,
            // The Split link survives edits — it's set/cleared by the
            // bridge flow, not by this form.
            splitShareAmount: existing.splitShareAmount,
            splitExpenseId: existing.splitExpenseId,
            revision: existing.resolvedRevision + 1
        ).withResolvedMerchantIdentity()
        removeExpenseIfNeeded(id: expenseId)
        mergeOrAppend(updated)
        ExpenseMutationCenter.post(.updated(previous: existing, current: updated))

        do {
            try await retryWithBackoff { [expensesService] in
                try await expensesService.updateExpense(updated, previousMonth: previousMonth)
            }
            AnalyticsTracker.shared.track(.expenseUpdated(expenseId: updated.id, category: updated.category))
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            syncMessage = pendingOfflineMutations > 0
                ? Strings.Sync.pendingChanges(pendingOfflineMutations)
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

            let enqueueResult = await offlineQueue.enqueue(
                OfflineExpenseMutation(
                    userId: userId,
                    month: updated.month ?? month,
                    previousMonth: previousMonth,
                    type: .update,
                    expense: updated
                )
            )
            guard enqueueResult.isAccepted else {
                removeExpenseIfNeeded(id: updated.id)
                mergeOrAppend(existing)
                ExpenseMutationCenter.post(.updated(previous: updated, current: existing))
                errorMessage = Strings.Sync.offlineQueueRejected
                return false
            }
            removeExpenseIfNeeded(id: expenseId)
            mergeOrAppend(updated)
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            applyOfflineEnqueueResult(enqueueResult, durableMessage: Strings.Sync.updateSavedOffline)
            lastUpdatedAt = Date()
            return true
        }
    }

    /// The personal↔Split bridge: marks a personal expense as split with
    /// friends. From here on, budget and spending math count `share`
    /// (what the dinner cost YOU) instead of the full fronted amount.
    @discardableResult
    public func linkExpenseToSplit(
        userId: String,
        expenseId: String,
        share: Decimal,
        splitExpenseId: String
    ) async -> Bool {
        guard let existing = expenses.first(where: { $0.id == expenseId }) else {
            errorMessage = Strings.Expenses.expenseNotFound
            return false
        }

        var updated = existing
        updated.splitShareAmount = share
        updated.splitExpenseId = splitExpenseId
        updated.revision = existing.resolvedRevision + 1

        removeExpenseIfNeeded(id: expenseId)
        mergeOrAppend(updated)
        ExpenseMutationCenter.post(.updated(previous: existing, current: updated))

        do {
            try await retryWithBackoff { [expensesService] in
                try await expensesService.updateExpense(updated)
            }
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

            let enqueueResult = await offlineQueue.enqueue(
                OfflineExpenseMutation(
                    userId: userId,
                    month: updated.month ?? month,
                    type: .update,
                    expense: updated
                )
            )
            guard enqueueResult.isAccepted else {
                removeExpenseIfNeeded(id: updated.id)
                mergeOrAppend(existing)
                ExpenseMutationCenter.post(.updated(previous: updated, current: existing))
                errorMessage = Strings.Sync.offlineQueueRejected
                return false
            }
            removeExpenseIfNeeded(id: expenseId)
            mergeOrAppend(updated)
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            applyOfflineEnqueueResult(enqueueResult, durableMessage: Strings.Sync.updateSavedOffline)
            lastUpdatedAt = Date()
            return true
        }
    }

    /// Puts a just-deleted expense back — the other half of undo-delete.
    /// Recreates the SAME document id, so the Split link, recurring link,
    /// and any references survive the round trip.
    public func restoreExpense(userId: String, expense: Expense) async -> Bool {
        guard !isMutating else { return false }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        var expense = expense
        // Recreating a deleted document starts a new concurrency sequence.
        // Carrying its old revision would make the very next edit look stale.
        expense.revision = 1

        mergeOrAppend(normalizeExpense(expense))
        ExpenseMutationCenter.post(.added(expense))

        do {
            try await retryWithBackoff { [expensesService] in
                try await expensesService.addExpense(expense)
            }
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            syncMessage = pendingOfflineMutations > 0
                ? Strings.Sync.pendingChanges(pendingOfflineMutations)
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

            let enqueueResult = await offlineQueue.enqueue(
                OfflineExpenseMutation(
                    userId: userId,
                    month: expense.month ?? month,
                    type: .add,
                    expense: expense
                )
            )
            guard enqueueResult.isAccepted else {
                removeExpenseIfNeeded(id: expense.id)
                ExpenseMutationCenter.post(.deleted(expense))
                errorMessage = Strings.Sync.offlineQueueRejected
                return false
            }
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            applyOfflineEnqueueResult(
                enqueueResult,
                durableMessage: Strings.Sync.pendingChanges(pendingOfflineMutations)
            )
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
                ? Strings.Sync.pendingChanges(pendingOfflineMutations)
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

            let enqueueResult = await offlineQueue.enqueue(
                OfflineExpenseMutation(
                    userId: userId,
                    month: month,
                    type: .delete,
                    expenseId: expenseId
                )
            )
            guard enqueueResult.isAccepted else {
                mergeOrAppend(existing)
                ExpenseMutationCenter.post(.added(existing))
                errorMessage = Strings.Sync.offlineQueueRejected
                return false
            }
            removeExpenseIfNeeded(id: expenseId)
            pendingOfflineMutations = await offlineQueue.pendingCount(userId: userId)
            applyOfflineEnqueueResult(enqueueResult, durableMessage: Strings.Sync.deleteSavedOffline)
            lastUpdatedAt = Date()
            return true
        }
    }

    /// Replaces the cached recurring rules and recomputes upcoming bills.
    /// Called by the host after rule mutations made elsewhere (entry
    /// composer, Bills tab) so this feed never hands the composer a stale
    /// rules list.
    public func applyRecurringRules(
        userId: String,
        rules: [RecurringRule],
        referenceDate: Date = Date(),
        daysAhead: Int = 30
    ) async {
        recurringRules = rules
        let skippedKeys = (try? await loadSkippedOccurrenceKeys(
            userId: userId,
            start: referenceDate,
            daysAhead: daysAhead
        )) ?? []
        upcomingBills = upcomingBillsCalculator.calculate(
            rules: rules,
            from: referenceDate,
            daysAhead: daysAhead,
            skippedOccurrenceKeys: skippedKeys
        )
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
        summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: homeCurrency)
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
        let naturalSearch = NaturalLanguageExpenseSearch.parse(
            searchQuery,
            calendar: calendar,
            referenceDate: searchReferenceDate
        )

        let pool = searchPool(for: naturalSearch)
        let matches = pool.expenses.filter { expense in
            matchesPrimaryFilter(expense)
            && NaturalLanguageExpenseSearch.matches(expense, parsed: naturalSearch, calendar: calendar)
            && matchesAmountFilter(expense, minimumAmount: minimumAmount, maximumAmount: maximumAmount)
        }
        // `expenses` is already date-descending, so in the common case (no
        // cross-month merge) the filtered slice keeps that order for free. Only
        // the merge can disturb ordering, so only pay for a sort then.
        filteredExpenses = pool.didMerge ? sortByDateDescending(matches) : matches

        scheduleCrossMonthFetchIfNeeded(for: naturalSearch)
    }

    // MARK: - Cross-Month Search

    /// Expenses the active search runs over. Always the current month; when the
    /// parsed query targets months outside the displayed one, any already-fetched
    /// months for that range are merged in (deduped by id, current month wins).
    private func searchPool(for parsed: ParsedExpenseSearch) -> (expenses: [Expense], didMerge: Bool) {
        guard let range = parsed.dateRange else { return (expenses, false) }
        let extraMonths = requiredMonthsOutsideCurrent(for: range)
        guard !extraMonths.isEmpty else { return (expenses, false) }

        var merged: [String: Expense] = [:]
        var didMerge = false
        for monthKey in extraMonths {
            guard let cached = crossMonthCache[monthKey] else { continue }
            didMerge = true
            for expense in cached { merged[expense.id] = expense }
        }
        // Nothing fetched yet for the out-of-month range: keep the (already
        // sorted) current month untouched so the common path stays allocation-free.
        guard didMerge else { return (expenses, false) }

        // Current month overrides any cached duplicate so live edits stay authoritative.
        for expense in expenses { merged[expense.id] = expense }
        return (Array(merged.values), true)
    }

    /// Kicks off (or skips) a background fetch of the months a date-ranged query
    /// needs but that aren't loaded yet, then re-runs `applyFilter` when they land.
    private func scheduleCrossMonthFetchIfNeeded(for parsed: ParsedExpenseSearch) {
        guard let userId = currentUserId, !userId.isEmpty,
              let range = parsed.dateRange else {
            resetCrossMonthSearchState()
            return
        }

        let extraMonths = requiredMonthsOutsideCurrent(for: range)
        guard !extraMonths.isEmpty else {
            resetCrossMonthSearchState()
            return
        }

        searchSpansOtherMonths = true
        otherMonthsInResults = extraMonths.reduce(into: 0) { count, monthKey in
            if crossMonthCache[monthKey] != nil { count += 1 }
        }

        let missingMonths = extraMonths.filter { crossMonthCache[$0] == nil }
        guard !missingMonths.isEmpty else {
            isSearchingOtherMonths = false
            return
        }

        crossMonthFetchTask?.cancel()
        crossMonthRequestID += 1
        let requestID = crossMonthRequestID
        let queryAtDispatch = searchQuery
        isSearchingOtherMonths = true

        crossMonthFetchTask = Task { [weak self] in
            guard let self else { return }
            var fetched: [String: [Expense]] = [:]
            for monthKey in missingMonths {
                if Task.isCancelled { break }
                do {
                    let items = try await self.expensesService.expenses(userId: userId, month: monthKey)
                    fetched[monthKey] = items
                } catch {
                    // Per-month failure: leave the month uncached so a later search
                    // can retry. Stop early on a clear offline error.
                    if self.isLikelyOfflineError(error) { break }
                }
            }

            guard !Task.isCancelled, requestID == self.crossMonthRequestID else { return }
            for (key, items) in fetched {
                if self.crossMonthCache[key] == nil {
                    self.crossMonthCacheOrder.append(key)
                }
                self.crossMonthCache[key] = items.map(self.normalizeExpense)
            }
            self.pruneCrossMonthCache()
            self.isSearchingOtherMonths = false
            // Only re-filter if the user hasn't moved on to a different query.
            if self.searchQuery == queryAtDispatch {
                self.applyFilter()
            }
        }
    }

    private func resetCrossMonthSearchState() {
        crossMonthFetchTask?.cancel()
        crossMonthFetchTask = nil
        if isSearchingOtherMonths { isSearchingOtherMonths = false }
        if searchSpansOtherMonths { searchSpansOtherMonths = false }
        if otherMonthsInResults != 0 { otherMonthsInResults = 0 }
    }

    /// Evict the oldest cached months once the cache exceeds its cap, so a long
    /// session of date-ranged searches can't grow memory without bound.
    private func pruneCrossMonthCache() {
        guard crossMonthCacheOrder.count > maxCachedCrossMonths else { return }
        let overflow = crossMonthCacheOrder.count - maxCachedCrossMonths
        let evicted = crossMonthCacheOrder.prefix(overflow)
        for monthKey in evicted {
            crossMonthCache.removeValue(forKey: monthKey)
        }
        crossMonthCacheOrder.removeFirst(overflow)
    }

    /// Month keys intersected by `range` (bounded by the look-back/ahead window)
    /// minus the currently displayed month.
    private func requiredMonthsOutsideCurrent(for range: DateInterval) -> [String] {
        monthsIntersecting(range).filter { $0 != month }
    }

    /// Enumerates the month keys a date range touches, clamped to a window around
    /// both the search reference date and the displayed month so unbounded ranges
    /// (`before`, `after`) stay safe while still covering historical browsing.
    func monthsIntersecting(_ range: DateInterval) -> [String] {
        let referenceMonthStart = calendar.dateInterval(of: .month, for: searchReferenceDate)?.start
            ?? calendar.startOfDay(for: searchReferenceDate)
        let displayedMonthStart = MonthKeyNavigator.date(from: month, calendar: calendar) ?? referenceMonthStart
        let anchorLow = min(referenceMonthStart, displayedMonthStart)
        let anchorHigh = max(referenceMonthStart, displayedMonthStart)
        guard
            let lowerBound = calendar.date(byAdding: .month, value: -maxCrossMonthLookback, to: anchorLow),
            let upperBoundExclusive = calendar.date(byAdding: .month, value: maxCrossMonthLookahead + 1, to: anchorHigh)
        else {
            return []
        }

        let start = max(range.start, lowerBound)
        let end = min(range.end, upperBoundExclusive)
        guard start < end, let firstMonthStart = calendar.dateInterval(of: .month, for: start)?.start else {
            return []
        }

        // Safety valve against pathological calendar arithmetic: never iterate
        // more than the bounded window's own month span.
        let spanMonths = calendar.dateComponents([.month], from: lowerBound, to: upperBoundExclusive).month ?? 0
        let maxIterations = max(0, spanMonths) + 2

        var months: [String] = []
        var cursor = firstMonthStart
        var iterations = 0
        while cursor < end, iterations <= maxIterations {
            months.append(MonthKeyFormatter.monthKey(for: cursor, calendar: calendar))
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else { break }
            cursor = next
            iterations += 1
        }
        return months
    }

    public func clearSearchFilters() {
        searchQuery = ""
        minimumAmountText = ""
        maximumAmountText = ""
    }

    /// Normalises an expense for display: the date snapped to the start of
    /// its day, the month key filled in, and merchant identity resolved.
    ///
    /// MUTATES A COPY rather than rebuilding field by field. The rebuild
    /// version listed 22 properties by hand and silently dropped three that
    /// were added later — `revision`, `splitShareAmount` and
    /// `splitExpenseId` — because nothing makes a memberwise call fail when a
    /// property is missing; it just gets the default.
    ///
    /// Both omissions were live bugs. Losing `revision` on every load
    /// disabled optimistic concurrency: every edit went out claiming revision
    /// 1, so the "this changed on another device" check could not fire and a
    /// stale edit could overwrite a newer server version. Losing the split
    /// link meant a bill you fronted counted its FULL amount against your
    /// budget instead of your share — the exact thing the personal↔Split
    /// bridge exists to get right.
    ///
    /// Copy-and-mutate carries every future property automatically.
    private func normalizeExpense(_ expense: Expense) -> Expense {
        var normalized = expense
        normalized.date = calendar.startOfDay(for: expense.date)
        normalized.month = expense.month
            ?? MonthKeyFormatter.monthKey(for: normalized.date, calendar: calendar)
        return normalized.withResolvedMerchantIdentity()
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
                return "The connection is taking longer than usual. Pull to refresh again."
            default:
                return "SpendWise cannot reach the network right now. Your saved data is still available."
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
        return "SpendWise could not finish that update. Try again in a moment."
    }

    /// Converts the storage-layer durability result into honest UI copy.
    /// A memory-only write remains usable for this process, but must never be
    /// described as saved because it will disappear if the app terminates.
    private func applyOfflineEnqueueResult(
        _ result: OfflineQueueEnqueueResult,
        durableMessage: String
    ) {
        switch result {
        case .persisted, .alreadyDurable:
            syncMessage = durableMessage
        case .memoryOnly:
            syncMessage = Strings.Sync.memoryOnlyWarning
            errorMessage = Strings.Sync.memoryOnlyWarning
        case .rejected:
            syncMessage = nil
            errorMessage = Strings.Sync.offlineQueueRejected
        }
    }

    private static func updatedMerchant(from patchMerchant: String?, existing: String?) -> String? {
        guard let patchMerchant else { return existing }
        let cleaned = MerchantCleanup.cleanedDisplayName(for: patchMerchant)
        return cleaned.isEmpty ? nil : cleaned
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
        var discardedIds: [String] = []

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
                        try await expensesService.updateExpense(
                            expense,
                            previousMonth: mutation.previousMonth
                        )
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
                if let conflict = error as? ExpenseEditConflictError {
                    // Keep the queued edit. Dropping it would silently lose
                    // the user's work; replaying it would overwrite a newer
                    // device. The next UI flow can reload and let the user
                    // apply the change deliberately.
                    errorMessage = conflict.localizedDescription
                    break
                }
                if isLikelyOfflineError(error) {
                    // Still offline — stop and retry the remainder later.
                    break
                }
                // PERMANENT failure (e.g. replaying an edit of an expense
                // that was deleted on another device → NOT_FOUND). Discard
                // the poisoned mutation and keep flushing: one bad record
                // must never dam the queue forever, silently blocking every
                // mutation queued behind it.
                discardedIds.append(mutation.id)
                CrashReporter.shared.record(error, context: "offline_queue.discarded_poisoned_mutation")
            }
        }

        let removable = flushedIds + discardedIds
        if !removable.isEmpty {
            await offlineQueue.remove(ids: removable)
        }
        return flushedIds.count
    }

    // MARK: - Live updates

    /// Starts (or moves) the live feed for the displayed month. Safe to call
    /// repeatedly — re-requesting the month already being observed does
    /// nothing. Callers should pair this with `stopLiveUpdates()` on sign-out
    /// and when the screen goes away.
    public func startLiveUpdates(userId: String, month observedMonth: String? = nil) {
        let targetMonth = observedMonth ?? month
        guard !userId.isEmpty, !targetMonth.isEmpty else { return }

        let key = "\(userId)|\(targetMonth)"
        guard key != liveKey else { return }
        stopLiveUpdates()

        let subscription = expensesService.observeExpenses(
            userId: userId,
            month: targetMonth,
            onUpdate: { [weak self] serverExpenses in
                Task { @MainActor [weak self] in
                    self?.receiveLiveExpenses(serverExpenses, userId: userId, month: targetMonth)
                }
            },
            onError: { [weak self] message in
                Task { @MainActor [weak self] in
                    // A live feed that drops is not worth an error screen —
                    // the one-shot load path is still the source of truth and
                    // the sync strip already reports staleness.
                    self?.liveErrorMessage = message
                }
            }
        )

        guard let subscription else { return }
        liveSubscription = subscription
        liveKey = key
    }

    public func stopLiveUpdates() {
        liveApplyTask?.cancel()
        liveApplyTask = nil
        liveSubscription?.cancel()
        liveSubscription = nil
        liveKey = nil
        latestLiveExpenses = nil
        liveErrorMessage = nil
    }

    /// Coalesces bursts: Firestore can deliver several snapshots in quick
    /// succession (a batch write, a flush of several queued mutations). Only
    /// the newest one is merged.
    private func receiveLiveExpenses(_ serverExpenses: [Expense], userId: String, month liveMonth: String) {
        guard liveKey == "\(userId)|\(liveMonth)" else { return }
        latestLiveExpenses = serverExpenses
        guard liveApplyTask == nil else { return }

        liveApplyTask = Task { @MainActor [weak self] in
            defer { self?.liveApplyTask = nil }
            while let self, let pendingSnapshot = self.latestLiveExpenses {
                self.latestLiveExpenses = nil
                await self.applyLiveExpenses(pendingSnapshot, userId: userId, month: liveMonth)
                if Task.isCancelled { return }
            }
        }
    }

    private func applyLiveExpenses(_ serverExpenses: [Expense], userId: String, month liveMonth: String) async {
        let pendingMutations = await offlineQueue.pendingMutations(userId: userId)
        // The month can change while we were awaiting the queue.
        guard liveKey == "\(userId)|\(liveMonth)", month == liveMonth else { return }

        let merged = applyOfflineMutations(pendingMutations, to: serverExpenses, month: liveMonth)
        expenses = sortByDateDescending(merged.map(normalizeExpense))
        summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: homeCurrency)
        applyFilter()
        lastSuccessfulMonth = liveMonth
        lastUpdatedAt = Date()
        liveErrorMessage = nil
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

    /// Whether a failed write should be parked and replayed rather than
    /// rolled back. Delegates to `BackendFailureClassifier`, which decides on
    /// status codes alone — this used to match English words in
    /// `localizedDescription`, so on a non-English device an ordinary offline
    /// failure read as a permanent rejection and the write was discarded.
    private func isLikelyOfflineError(_ error: Error) -> Bool {
        BackendFailureClassifier.isTransient(error)
    }
}
