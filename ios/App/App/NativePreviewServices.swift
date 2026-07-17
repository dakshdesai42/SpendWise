import UIKit
import SwiftUI
import UserNotifications
#if canImport(SpendWiseNativeCore)
@preconcurrency import SpendWiseNativeCore
#endif

actor NativePrototypeDataStore {
    private(set) var currentUserId: String?
    private var profilesByUserId: [String: UserProfile] = [:]
    private var expensesByUserMonth: [String: [Expense]] = [:]
    private var recurringRulesByUser: [String: [RecurringRule]] = [:]
    private var skippedOccurrenceKeysByUser: [String: Set<String>] = [:]
    private var budgetsByUserMonth: [String: BudgetData] = [:]
    private var activeGoalsCountByUser: [String: Int] = [:]
    private let calendar = Calendar.current

    init() {}

    func sessionUserId() -> String? {
        currentUserId
    }

    func setSessionUserId(_ userId: String?) {
        currentUserId = userId
    }

    func profile(userId: String) -> UserProfile? {
        profilesByUserId[userId]
    }

    func upsertProfile(_ profile: UserProfile) {
        profilesByUserId[profile.id] = profile
    }

    func deleteUserData(userId: String) {
        profilesByUserId.removeValue(forKey: userId)
        recurringRulesByUser.removeValue(forKey: userId)
        skippedOccurrenceKeysByUser.removeValue(forKey: userId)
        activeGoalsCountByUser.removeValue(forKey: userId)

        for key in expensesByUserMonth.keys where key.hasPrefix("\(userId)::") {
            expensesByUserMonth.removeValue(forKey: key)
        }
        for key in budgetsByUserMonth.keys where key.hasPrefix("\(userId)::") {
            budgetsByUserMonth.removeValue(forKey: key)
        }

        if currentUserId == userId {
            currentUserId = nil
        }
    }

    func ensureSeedData(userId: String, displayName: String = "SpendWise User", email: String = "user@spendwise.app", currency: String = "USD") {
        if profilesByUserId[userId] == nil {
            profilesByUserId[userId] = UserProfile(
                id: userId,
                displayName: displayName,
                email: email,
                currency: currency
            )
        }

        let currentMonth = MonthKeyFormatter.monthKey(for: Date(), calendar: calendar)
        let monthStoreKey = monthlyStoreKey(userId: userId, month: currentMonth)

        if expensesByUserMonth[monthStoreKey] == nil {
            let now = Date()
            expensesByUserMonth[monthStoreKey] = [
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Chipotle",
                    category: "food",
                    amount: Decimal(string: "14.25")!,
                    currency: "USD",
                    date: now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Uber to campus",
                    category: "transport",
                    amount: Decimal(string: "12.80")!,
                    currency: "USD",
                    date: now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Trader Joe's groceries",
                    category: "food",
                    amount: Decimal(string: "67.42")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -1, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Amazon - headphones",
                    category: "shopping",
                    amount: Decimal(string: "49.99")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -1, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "CVS Pharmacy",
                    category: "health",
                    amount: Decimal(string: "23.15")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -2, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Movie tickets",
                    category: "entertainment",
                    amount: Decimal(string: "28.00")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -3, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Coursera subscription",
                    category: "education",
                    amount: Decimal(string: "39.00")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -4, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Waymo ride",
                    category: "transport",
                    amount: Decimal(string: "15.30")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -5, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "DoorDash dinner",
                    category: "food",
                    amount: Decimal(string: "24.10")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -5, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Paycheck",
                    category: "salary",
                    amount: Decimal(string: "2100.00")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -6, to: now) ?? now,
                    month: currentMonth,
                    type: .income
                ),
            ]
        }

        if recurringRulesByUser[userId] == nil {
            let firstOfMonth = MonthKeyNavigator.date(from: currentMonth, calendar: calendar) ?? Date()
            recurringRulesByUser[userId] = [
                RecurringRule(
                    id: "rent-\(userId)",
                    userId: userId,
                    note: "Rent",
                    amount: Decimal(string: "950.00")!,
                    category: "rent",
                    currency: "USD",
                    frequency: .monthly,
                    startDate: firstOfMonth,
                    isActive: true
                ),
                RecurringRule(
                    id: "gym-\(userId)",
                    userId: userId,
                    note: "Gym membership",
                    amount: Decimal(string: "29.99")!,
                    category: "health",
                    currency: "USD",
                    frequency: .monthly,
                    startDate: calendar.date(byAdding: .day, value: -14, to: Date()) ?? Date(),
                    isActive: true
                ),
                RecurringRule(
                    id: "netflix-\(userId)",
                    userId: userId,
                    note: "Netflix",
                    amount: Decimal(string: "15.49")!,
                    category: "entertainment",
                    currency: "USD",
                    frequency: .monthly,
                    startDate: firstOfMonth,
                    isActive: true
                ),
                RecurringRule(
                    id: "spotify-\(userId)",
                    userId: userId,
                    note: "Spotify Premium",
                    amount: Decimal(string: "10.99")!,
                    category: "subscription",
                    currency: "USD",
                    frequency: .monthly,
                    startDate: firstOfMonth,
                    isActive: true
                ),
            ]
        }

        if budgetsByUserMonth[monthStoreKey] == nil {
            budgetsByUserMonth[monthStoreKey] = BudgetData(
                overall: Decimal(string: "2500.00")!,
                categories: [
                    "food": Decimal(string: "600.00")!,
                    "transport": Decimal(string: "300.00")!,
                    "rent": Decimal(string: "950.00")!,
                    "entertainment": Decimal(string: "200.00")!,
                    "shopping": Decimal(string: "250.00")!,
                    "health": Decimal(string: "100.00")!,
                    "education": Decimal(string: "100.00")!,
                ],
                currency: "USD"
            )
        }
        if activeGoalsCountByUser[userId] == nil {
            activeGoalsCountByUser[userId] = 2
        }
        if skippedOccurrenceKeysByUser[userId] == nil {
            skippedOccurrenceKeysByUser[userId] = []
        }
    }

    func monthlyExpenses(userId: String, month: String) -> [Expense] {
        expensesByUserMonth[monthlyStoreKey(userId: userId, month: month), default: []]
    }

    func addExpense(_ expense: Expense) {
        let normalizedMonth = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date, calendar: calendar)
        let key = monthlyStoreKey(userId: expense.userId, month: normalizedMonth)
        var current = expensesByUserMonth[key, default: []]
        current.append(expense)
        expensesByUserMonth[key] = current
    }

    func updateExpense(_ expense: Expense) {
        removeExpense(expenseId: expense.id)
        addExpense(expense)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) {
        let key = monthlyStoreKey(userId: userId, month: month)
        var monthExpenses = expensesByUserMonth[key, default: []]
        monthExpenses.removeAll { $0.id == expenseId }
        expensesByUserMonth[key] = monthExpenses
    }

    func removeExpense(expenseId: String) {
        for key in expensesByUserMonth.keys {
            var values = expensesByUserMonth[key, default: []]
            let originalCount = values.count
            values.removeAll { $0.id == expenseId }
            if values.count != originalCount {
                expensesByUserMonth[key] = values
            }
        }
    }

    func recurringRules(userId: String) -> [RecurringRule] {
        recurringRulesByUser[userId, default: []]
    }

    func addRecurringRule(userId: String, rule: RecurringRule) {
        var rules = recurringRulesByUser[userId, default: []]
        rules.insert(rule, at: 0)
        recurringRulesByUser[userId] = rules
    }

    func updateRecurringRule(userId: String, rule: RecurringRule) {
        var rules = recurringRulesByUser[userId, default: []]
        if let idx = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[idx] = rule
        }
        recurringRulesByUser[userId] = rules
    }

    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) {
        var rules = recurringRulesByUser[userId, default: []]
        if let idx = rules.firstIndex(where: { $0.id == ruleId }) {
            var rule = rules[idx]
            rule = RecurringRule(
                id: rule.id,
                userId: rule.userId,
                note: rule.note,
                amount: rule.amount,
                category: rule.category,
                categoryId: rule.categoryId,
                currency: rule.currency,
                frequency: rule.frequency,
                startDate: rule.startDate,
                isActive: isActive,
                createdAt: rule.createdAt
            )
            rules[idx] = rule
        }
        recurringRulesByUser[userId] = rules
    }

    func deleteRecurringRule(userId: String, ruleId: String) {
        var rules = recurringRulesByUser[userId, default: []]
        rules.removeAll { $0.id == ruleId }
        recurringRulesByUser[userId] = rules

        for key in expensesByUserMonth.keys where key.hasPrefix("\(userId)::") {
            var values = expensesByUserMonth[key, default: []]
            values.removeAll { $0.recurringId == ruleId }
            expensesByUserMonth[key] = values
        }
    }

    func skippedOccurrenceKeys(userId: String) -> Set<String> {
        skippedOccurrenceKeysByUser[userId, default: []]
    }

    func addSkippedOccurrenceKey(userId: String, occurrenceKey: String) {
        var keys = skippedOccurrenceKeysByUser[userId, default: []]
        keys.insert(occurrenceKey)
        skippedOccurrenceKeysByUser[userId] = keys
    }

    func removeSkippedOccurrenceKey(userId: String, occurrenceKey: String) {
        var keys = skippedOccurrenceKeysByUser[userId, default: []]
        keys.remove(occurrenceKey)
        skippedOccurrenceKeysByUser[userId] = keys
    }

    func budget(userId: String, month: String) -> BudgetData? {
        budgetsByUserMonth[monthlyStoreKey(userId: userId, month: month)]
    }

    func setBudget(userId: String, month: String, budget: BudgetData) {
        budgetsByUserMonth[monthlyStoreKey(userId: userId, month: month)] = budget
    }

    func removeBudget(userId: String, month: String) {
        budgetsByUserMonth.removeValue(forKey: monthlyStoreKey(userId: userId, month: month))
    }

    func activeGoalsCount(userId: String) -> Int {
        activeGoalsCountByUser[userId, default: 0]
    }

    func hasRecurringOccurrence(userId: String, month: String, occurrenceKey: String) -> Bool {
        let key = monthlyStoreKey(userId: userId, month: month)
        return expensesByUserMonth[key, default: []].contains { $0.recurringOccurrenceKey == occurrenceKey }
    }

    func removeRecurringOccurrence(userId: String, month: String, occurrenceKey: String) -> Bool {
        let key = monthlyStoreKey(userId: userId, month: month)
        var values = expensesByUserMonth[key, default: []]
        let originalCount = values.count
        values.removeAll { $0.recurringOccurrenceKey == occurrenceKey }
        expensesByUserMonth[key] = values
        return values.count != originalCount
    }

    private func monthlyStoreKey(userId: String, month: String) -> String {
        "\(userId)::\(month)"
    }
}

final class NativePrototypeAuthService: AuthActionService {
    private let store: NativePrototypeDataStore

    init(store: NativePrototypeDataStore) {
        self.store = store
    }

    func currentUserId() async throws -> String? {
        await store.sessionUserId()
    }

    func loadProfile(userId: String) async throws -> UserProfile {
        if let profile = await store.profile(userId: userId) {
            return profile
        }
        throw NSError(domain: "NativePrototypeAuthService", code: 404, userInfo: [
            NSLocalizedDescriptionKey: "SpendWise could not find this profile. Sign in again to continue."
        ])
    }

    func updateProfile(
        userId: String,
        displayName: String,
        email: String,
        currentPassword: String?
    ) async throws -> ProfileUpdateResult {
        let cleanDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanDisplayName.isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Display name is required."
            ])
        }

        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanEmail.contains("@"), cleanEmail.contains(".") else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Enter a valid email address."
            ])
        }

        if var profile = await store.profile(userId: userId) {
            let existingEmail = profile.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if cleanEmail != existingEmail {
                let password = currentPassword?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !password.isEmpty else {
                    throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                        NSLocalizedDescriptionKey: "Enter your current password to change your email."
                    ])
                }
            }

            profile.displayName = cleanDisplayName
            profile.email = cleanEmail
            await store.upsertProfile(profile)
            return ProfileUpdateResult(profile: profile)
        }

        throw NSError(domain: "NativePrototypeAuthService", code: 404, userInfo: [
            NSLocalizedDescriptionKey: "SpendWise could not find this profile. Sign in again to continue."
        ])
    }

    func updateCurrency(userId: String, currency: String) async throws {
        if var profile = await store.profile(userId: userId) {
            profile.currency = currency
            await store.upsertProfile(profile)
        }
    }

    func updatePassword(currentPassword: String, newPassword: String) async throws {
        guard !currentPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Current password is required."
            ])
        }
        guard newPassword.count >= 6 else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "New password must be at least 6 characters."
            ])
        }
    }

    func deleteAccount(userId: String, currentPassword: String) async throws {
        guard !currentPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Current password is required."
            ])
        }
        await store.deleteUserData(userId: userId)
    }

    func signOut() async throws {
        await store.setSessionUserId(nil)
    }

    func signIn(email: String, password: String) async throws -> String {
        guard !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Email is required."
            ])
        }
        guard !password.isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Password is required."
            ])
        }

        let userId = "demo-user"
        await store.ensureSeedData(
            userId: userId,
            displayName: "Daksh",
            email: email.lowercased(),
            currency: "USD"
        )
        await store.setSessionUserId(userId)
        return userId
    }

    func signUp(
        email: String,
        password: String,
        displayName: String,
        currency: String
    ) async throws -> String {
        guard !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Email is required."
            ])
        }
        guard password.count >= 6 else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Password must be at least 6 characters."
            ])
        }
        let cleanDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let userId = cleanDisplayName.isEmpty ? "demo-user" : "user-\(abs(cleanDisplayName.hashValue))"
        await store.ensureSeedData(
            userId: userId,
            displayName: cleanDisplayName.isEmpty ? "SpendWise User" : cleanDisplayName,
            email: email.lowercased(),
            currency: currency
        )
        await store.setSessionUserId(userId)
        return userId
    }

    func sendPasswordReset(email: String) async throws {
        guard !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Email is required."
            ])
        }
    }
}

final class NativePrototypeExpensesService: ExpensesService {
    private let store: NativePrototypeDataStore
    private let calendar = Calendar.current

    init(store: NativePrototypeDataStore) {
        self.store = store
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        await store.ensureSeedData(userId: userId)
        return await store.monthlyExpenses(userId: userId, month: month)
    }

    func addExpense(_ expense: Expense) async throws {
        var normalized = expense
        let normalizedDate = calendar.startOfDay(for: expense.date)
        normalized.date = normalizedDate
        normalized.month = expense.month ?? MonthKeyFormatter.monthKey(for: normalizedDate, calendar: calendar)
        await store.addExpense(normalized)
    }

    func updateExpense(_ expense: Expense) async throws {
        var normalized = expense
        let normalizedDate = calendar.startOfDay(for: expense.date)
        normalized.date = normalizedDate
        normalized.month = expense.month ?? MonthKeyFormatter.monthKey(for: normalizedDate, calendar: calendar)
        await store.updateExpense(normalized)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        await store.deleteExpense(userId: userId, expenseId: expenseId, month: month)
    }
}

final class NativePrototypeRecurringService: RecurringService, RecurringSkipService {
    private let store: NativePrototypeDataStore
    private let calendar = Calendar.current
    private let calculator = UpcomingBillsCalculator(calendar: .current)

    init(store: NativePrototypeDataStore) {
        self.store = store
    }

    func recurringRules(userId: String) async throws -> [RecurringRule] {
        await store.ensureSeedData(userId: userId)
        return await store.recurringRules(userId: userId)
    }

    func autoPost(userId: String, month: String) async throws {
        await store.ensureSeedData(userId: userId)
        let rules = await store.recurringRules(userId: userId)
        let skipped = await store.skippedOccurrenceKeys(userId: userId)

        guard let monthStart = MonthKeyNavigator.date(from: month, calendar: calendar),
              let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: monthStart),
              let monthEnd = calendar.date(byAdding: .day, value: -1, to: nextMonthStart),
              let span = calendar.dateComponents([.day], from: monthStart, to: monthEnd).day else {
            return
        }

        let upcoming = calculator.calculate(
            rules: rules,
            from: monthStart,
            daysAhead: max(span, 0),
            skippedOccurrenceKeys: skipped
        )

        for bill in upcoming {
            let billMonth = MonthKeyFormatter.monthKey(for: bill.dueDate, calendar: calendar)
            guard billMonth == month else { continue }
            let occurrenceKey = "\(bill.recurringRuleId):\(DayKeyFormatter.dayKey(for: bill.dueDate, calendar: calendar))"
            let exists = await store.hasRecurringOccurrence(userId: userId, month: month, occurrenceKey: occurrenceKey)
            if exists { continue }

            let expense = Expense(
                id: UUID().uuidString,
                userId: userId,
                note: bill.note,
                category: bill.category,
                amount: bill.amount,
                amountHome: bill.amount,
                exchangeRate: Decimal(string: "1.0"),
                currency: bill.currency,
                date: bill.dueDate,
                month: month,
                type: .expense,
                isRecurring: true,
                recurringId: bill.recurringRuleId,
                recurringOccurrenceKey: occurrenceKey
            )
            await store.addExpense(expense)
        }
    }

    func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal?) async throws {
        await store.ensureSeedData(userId: userId)
        let month = MonthKeyFormatter.monthKey(for: bill.dueDate, calendar: calendar)
        let occurrenceKey = "\(bill.recurringRuleId):\(DayKeyFormatter.dayKey(for: bill.dueDate, calendar: calendar))"

        let alreadyExists = await store.hasRecurringOccurrence(
            userId: userId,
            month: month,
            occurrenceKey: occurrenceKey
        )
        guard !alreadyExists else { return }

        let postedAmount = customAmount ?? bill.amount
        let expense = Expense(
            id: UUID().uuidString,
            userId: userId,
            note: bill.note,
            category: bill.category,
            amount: postedAmount,
            amountHome: postedAmount,
            exchangeRate: Decimal(string: "1.0"),
            currency: bill.currency,
            date: bill.dueDate,
            month: month,
            type: .expense,
            isRecurring: true,
            recurringId: bill.recurringRuleId,
            recurringOccurrenceKey: occurrenceKey
        )
        await store.addSkippedOccurrenceKey(userId: userId, occurrenceKey: occurrenceKey)
        await store.addExpense(expense)
    }

    func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws {
        await store.ensureSeedData(userId: userId)
        let month = MonthKeyFormatter.monthKey(for: dueDate, calendar: calendar)
        let occurrenceKey = "\(recurringRuleId):\(DayKeyFormatter.dayKey(for: dueDate, calendar: calendar))"
        await store.addSkippedOccurrenceKey(userId: userId, occurrenceKey: occurrenceKey)
        _ = await store.removeRecurringOccurrence(
            userId: userId,
            month: month,
            occurrenceKey: occurrenceKey
        )
    }

    func createRecurringRule(userId: String, rule: RecurringRule) async throws {
        await store.addRecurringRule(userId: userId, rule: rule)
    }

    func updateRecurringRule(userId: String, rule: RecurringRule) async throws {
        await store.updateRecurringRule(userId: userId, rule: rule)
    }

    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws {
        await store.setRecurringRuleActive(userId: userId, ruleId: ruleId, isActive: isActive)
    }

    func deleteRecurringRule(userId: String, ruleId: String) async throws {
        await store.deleteRecurringRule(userId: userId, ruleId: ruleId)
    }

    func skippedOccurrenceKeys(userId: String, from startDate: Date, daysAhead: Int) async throws -> Set<String> {
        _ = startDate
        _ = daysAhead
        return await store.skippedOccurrenceKeys(userId: userId)
    }
}

final class NativePrototypeBudgetService: BudgetDataService {
    private let store: NativePrototypeDataStore

    init(store: NativePrototypeDataStore) {
        self.store = store
    }

    func monthlyBudget(userId: String, month: String) async throws -> Decimal? {
        await store.ensureSeedData(userId: userId)
        return await store.budget(userId: userId, month: month)?.overall
    }

    func loadBudget(userId: String, month: String) async throws -> BudgetData? {
        await store.ensureSeedData(userId: userId)
        return await store.budget(userId: userId, month: month)
    }

    func saveBudget(userId: String, month: String, budget: BudgetData) async throws {
        await store.setBudget(userId: userId, month: month, budget: budget)
    }

    func deleteBudget(userId: String, month: String) async throws {
        await store.removeBudget(userId: userId, month: month)
    }
}

final class NativePrototypeGoalsService: GoalsDataService {
    private let store: NativePrototypeDataStore

    init(store: NativePrototypeDataStore) {
        self.store = store
    }

    func activeGoalsCount(userId: String) async throws -> Int {
        await store.ensureSeedData(userId: userId)
        return await store.activeGoalsCount(userId: userId)
    }

    func loadGoals(userId: String) async throws -> [SavingsGoal] {
        // Stub returns empty for prototype
        return []
    }

    func addGoal(_ goal: SavingsGoal) async throws {}
    func updateGoal(_ goal: SavingsGoal) async throws {}
    func deleteGoal(userId: String, goalId: String) async throws {}
    func addSavings(userId: String, goalId: String, amount: Decimal) async throws {}
}

// MARK: - Merchant Detail presentation target
