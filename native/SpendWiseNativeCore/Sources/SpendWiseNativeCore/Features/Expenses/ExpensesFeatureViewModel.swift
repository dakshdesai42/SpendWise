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

    public var filter: ExpensesFilter = .all {
        didSet { applyFilter() }
    }
    public var searchQuery: String = "" {
        didSet { applyFilter() }
    }
    public var minimumAmountText: String = "" {
        didSet { applyFilter() }
    }
    public var maximumAmountText: String = "" {
        didSet { applyFilter() }
    }
    public private(set) var filteredExpenses: [Expense] = []

    public private(set) var isLoading = false
    public private(set) var isMutating = false
    public private(set) var errorMessage: String?

    public var hasActiveSearchFilters: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        parsedAmount(from: minimumAmountText) != nil ||
        parsedAmount(from: maximumAmountText) != nil
    }

    private let expensesService: ExpensesService
    private let recurringService: RecurringService
    private let upcomingBillsCalculator: UpcomingBillsCalculator
    private let calendar: Calendar

    public init(
        month: String = MonthKeyFormatter.monthKey(for: Date()),
        expensesService: ExpensesService,
        recurringService: RecurringService,
        upcomingBillsCalculator: UpcomingBillsCalculator = UpcomingBillsCalculator(),
        calendar: Calendar = .current
    ) {
        self.month = month
        self.expensesService = expensesService
        self.recurringService = recurringService
        self.upcomingBillsCalculator = upcomingBillsCalculator
        self.calendar = calendar
    }

    public func load(
        userId: String,
        month requestedMonth: String? = nil,
        referenceDate: Date = Date(),
        daysAhead: Int = 30
    ) async {
        if let requestedMonth {
            month = requestedMonth
        }

        isLoading = true
        defer { isLoading = false }
        errorMessage = nil

        do {
            try await recurringService.autoPost(userId: userId, month: month)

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

            expenses = sortByDateDescending(nextExpenses.map(normalizeExpense))
            recurringRules = nextRules
            summary = ExpenseSummaryCalculator.summarize(expenses)
            upcomingBills = upcomingBillsCalculator.calculate(
                rules: nextRules,
                from: referenceDate,
                daysAhead: daysAhead,
                skippedOccurrenceKeys: nextSkippedKeys
            )
            applyFilter()
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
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
            errorMessage = "Amount must be greater than zero."
            return false
        }
        guard !draft.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Category is required."
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        let id = UUID().uuidString
        let normalizedDate = calendar.startOfDay(for: draft.date)
        let expense = Expense(
            id: id,
            userId: userId,
            note: draft.note.trimmingCharacters(in: .whitespacesAndNewlines),
            category: draft.category.trimmingCharacters(in: .whitespacesAndNewlines),
            amount: draft.amount,
            amountHome: draft.amountHome,
            exchangeRate: draft.exchangeRate,
            currency: draft.currency,
            date: normalizedDate,
            month: MonthKeyFormatter.monthKey(for: normalizedDate, calendar: calendar),
            type: draft.type,
            isRecurring: draft.isRecurring,
            recurringId: draft.recurringId,
            recurringOccurrenceKey: draft.recurringOccurrenceKey
        )

        do {
            try await expensesService.addExpense(expense)
            mergeOrAppend(expense)
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    public func updateExpense(userId: String, expenseId: String, patch: ExpensePatch) async -> Bool {
        guard !isMutating else { return false }
        guard let existing = expenses.first(where: { $0.id == expenseId }) else {
            errorMessage = "Expense not found."
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        let updatedDate = patch.date.map { calendar.startOfDay(for: $0) } ?? existing.date
        let updated = Expense(
            id: existing.id,
            userId: existing.userId,
            note: patch.note ?? existing.note,
            category: patch.category ?? existing.category,
            amount: patch.amount ?? existing.amount,
            amountHome: patch.amountHome ?? existing.amountHome,
            exchangeRate: patch.exchangeRate ?? existing.exchangeRate,
            currency: patch.currency ?? existing.currency,
            date: updatedDate,
            month: MonthKeyFormatter.monthKey(for: updatedDate, calendar: calendar),
            type: patch.type ?? existing.type,
            isRecurring: patch.isRecurring ?? existing.isRecurring,
            recurringId: patch.recurringId ?? existing.recurringId,
            recurringOccurrenceKey: patch.recurringOccurrenceKey ?? existing.recurringOccurrenceKey
        )

        do {
            try await expensesService.updateExpense(updated)
            removeExpenseIfNeeded(id: expenseId)
            mergeOrAppend(updated)
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    public func deleteExpense(userId: String, expenseId: String) async -> Bool {
        guard !isMutating else { return false }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        do {
            try await expensesService.deleteExpense(userId: userId, expenseId: expenseId, month: month)
            removeExpenseIfNeeded(id: expenseId)
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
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

        if let index = expenses.firstIndex(where: { $0.id == normalized.id }) {
            expenses[index] = normalized
        } else {
            expenses.append(normalized)
        }
        recalculateDerivedState()
    }

    private func removeExpenseIfNeeded(id: String) {
        if let index = expenses.firstIndex(where: { $0.id == id }) {
            expenses.remove(at: index)
            recalculateDerivedState()
        }
    }

    private func recalculateDerivedState() {
        expenses = sortByDateDescending(expenses)
        summary = ExpenseSummaryCalculator.summarize(expenses)
        applyFilter()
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
            category: expense.category,
            amount: expense.amount,
            amountHome: expense.amountHome,
            exchangeRate: expense.exchangeRate,
            currency: expense.currency,
            date: normalizedDate,
            month: expense.month ?? MonthKeyFormatter.monthKey(for: normalizedDate, calendar: calendar),
            type: expense.type,
            isRecurring: expense.isRecurring,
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
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }
        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallback.isEmpty {
            return fallback
        }
        return "Operation failed."
    }

    private func matchesPrimaryFilter(_ expense: Expense) -> Bool {
        switch filter {
        case .all:
            return true
        case .recurring:
            return expense.isRecurring
        case .category(let category):
            let normalized = category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return expense.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized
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
}
