import Foundation
@testable import SpendWiseNativeCore

enum StubError: Error, LocalizedError {
    case forced

    var errorDescription: String? {
        "Forced startup failure"
    }
}

struct AuthServiceStub: AuthActionService {
    var currentUserIdHandler: () async throws -> String?
    var loadProfileHandler: (String) async throws -> UserProfile
    var signOutHandler: () async throws -> Void = {}
    var signInHandler: (String, String) async throws -> String = { _, _ in "user-1" }
    var signUpHandler: (String, String, String, String, String) async throws -> String = { _, _, _, _, _ in "user-1" }
    var sendPasswordResetHandler: (String) async throws -> Void = { _ in }

    func currentUserId() async throws -> String? {
        try await currentUserIdHandler()
    }

    func loadProfile(userId: String) async throws -> UserProfile {
        try await loadProfileHandler(userId)
    }

    func signOut() async throws {
        try await signOutHandler()
    }

    func signIn(email: String, password: String) async throws -> String {
        try await signInHandler(email, password)
    }

    func signUp(
        email: String,
        password: String,
        displayName: String,
        homeCurrency: String,
        hostCurrency: String
    ) async throws -> String {
        try await signUpHandler(email, password, displayName, homeCurrency, hostCurrency)
    }

    func sendPasswordReset(email: String) async throws {
        try await sendPasswordResetHandler(email)
    }
}

struct ExpensesServiceStub: ExpensesService {
    var expensesHandler: (String, String) async throws -> [Expense]
    var addExpenseHandler: (Expense) async throws -> Void = { _ in }
    var updateExpenseHandler: (Expense) async throws -> Void = { _ in }
    var deleteExpenseHandler: (String, String, String) async throws -> Void = { _, _, _ in }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        try await expensesHandler(userId, month)
    }

    func addExpense(_ expense: Expense) async throws {
        try await addExpenseHandler(expense)
    }

    func updateExpense(_ expense: Expense) async throws {
        try await updateExpenseHandler(expense)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        try await deleteExpenseHandler(userId, expenseId, month)
    }
}

struct RecurringServiceStub: RecurringService {
    var recurringRulesHandler: (String) async throws -> [RecurringRule]
    var autoPostHandler: (String, String) async throws -> Void = { _, _ in }
    var deleteRecurringRuleHandler: (String, String) async throws -> Void = { _, _ in }

    func recurringRules(userId: String) async throws -> [RecurringRule] {
        try await recurringRulesHandler(userId)
    }

    func autoPost(userId: String, month: String) async throws {
        try await autoPostHandler(userId, month)
    }

    func deleteRecurringRule(userId: String, ruleId: String) async throws {
        try await deleteRecurringRuleHandler(userId, ruleId)
    }
}

struct RecurringServiceWithSkipsStub: RecurringService, RecurringSkipService {
    var recurringRulesHandler: (String) async throws -> [RecurringRule]
    var autoPostHandler: (String, String) async throws -> Void = { _, _ in }
    var deleteRecurringRuleHandler: (String, String) async throws -> Void = { _, _ in }
    var skippedKeysHandler: (String, Date, Int) async throws -> Set<String> = { _, _, _ in [] }

    func recurringRules(userId: String) async throws -> [RecurringRule] {
        try await recurringRulesHandler(userId)
    }

    func autoPost(userId: String, month: String) async throws {
        try await autoPostHandler(userId, month)
    }

    func deleteRecurringRule(userId: String, ruleId: String) async throws {
        try await deleteRecurringRuleHandler(userId, ruleId)
    }

    func skippedOccurrenceKeys(userId: String, from startDate: Date, daysAhead: Int) async throws -> Set<String> {
        try await skippedKeysHandler(userId, startDate, daysAhead)
    }
}

struct BudgetServiceStub: BudgetService {
    var budgetHandler: (String, String) async throws -> Decimal?

    func monthlyBudget(userId: String, month: String) async throws -> Decimal? {
        try await budgetHandler(userId, month)
    }
}

struct BudgetDataServiceStub: BudgetDataService {
    var budgetHandler: (String, String) async throws -> Decimal? = { _, _ in nil }
    var loadBudgetHandler: (String, String) async throws -> BudgetData? = { _, _ in nil }
    var saveBudgetHandler: (String, String, BudgetData) async throws -> Void = { _, _, _ in }
    var deleteBudgetHandler: (String, String) async throws -> Void = { _, _ in }

    func monthlyBudget(userId: String, month: String) async throws -> Decimal? {
        try await budgetHandler(userId, month)
    }

    func loadBudget(userId: String, month: String) async throws -> BudgetData? {
        try await loadBudgetHandler(userId, month)
    }

    func saveBudget(userId: String, month: String, budget: BudgetData) async throws {
        try await saveBudgetHandler(userId, month, budget)
    }

    func deleteBudget(userId: String, month: String) async throws {
        try await deleteBudgetHandler(userId, month)
    }
}

struct GoalsServiceStub: GoalsService {
    var goalsHandler: (String) async throws -> Int

    func activeGoalsCount(userId: String) async throws -> Int {
        try await goalsHandler(userId)
    }
}
