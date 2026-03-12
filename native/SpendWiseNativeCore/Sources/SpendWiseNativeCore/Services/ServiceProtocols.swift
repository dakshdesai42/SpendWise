import Foundation

public protocol AuthService {
    func currentUserId() async throws -> String?
    func loadProfile(userId: String) async throws -> UserProfile
    func signOut() async throws
}

public protocol AuthActionService: AuthService {
    func signIn(email: String, password: String) async throws -> String
    func signUp(
        email: String,
        password: String,
        displayName: String,
        homeCurrency: String,
        hostCurrency: String
    ) async throws -> String
    func sendPasswordReset(email: String) async throws
}

public protocol ExpensesService {
    func expenses(userId: String, month: String) async throws -> [Expense]
    func addExpense(_ expense: Expense) async throws
    func updateExpense(_ expense: Expense) async throws
    func deleteExpense(userId: String, expenseId: String, month: String) async throws
}

public protocol RecurringService {
    func recurringRules(userId: String) async throws -> [RecurringRule]
    func autoPost(userId: String, month: String) async throws
    func deleteRecurringRule(userId: String, ruleId: String) async throws
}

public protocol RecurringSkipService {
    func skippedOccurrenceKeys(
        userId: String,
        from startDate: Date,
        daysAhead: Int
    ) async throws -> Set<String>
}

public protocol BudgetService {
    func monthlyBudget(userId: String, month: String) async throws -> Decimal?
}

public protocol BudgetDataService: BudgetService {
    func loadBudget(userId: String, month: String) async throws -> BudgetData?
    func saveBudget(userId: String, month: String, budget: BudgetData) async throws
    func deleteBudget(userId: String, month: String) async throws
}

public protocol GoalsService {
    func activeGoalsCount(userId: String) async throws -> Int
}
