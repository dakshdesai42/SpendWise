import Foundation

public struct ProfileUpdateResult: Equatable, Codable {
    public var profile: UserProfile
    public var pendingEmailVerificationAddress: String?

    public init(
        profile: UserProfile,
        pendingEmailVerificationAddress: String? = nil
    ) {
        self.profile = profile
        self.pendingEmailVerificationAddress = pendingEmailVerificationAddress
    }
}

public protocol AuthService {
    func currentUserId() async throws -> String?
    func loadProfile(userId: String) async throws -> UserProfile
    func updateProfile(
        userId: String,
        displayName: String,
        email: String,
        currentPassword: String?
    ) async throws -> ProfileUpdateResult
    func updateCurrency(userId: String, currency: String) async throws
    func updatePassword(currentPassword: String, newPassword: String) async throws
    func deleteAccount(userId: String, currentPassword: String) async throws
    func signOut() async throws
}

public protocol ProfilePhotoService {
    func uploadProfilePhoto(userId: String, imageData: Data) async throws -> String
    func updatePhotoURL(userId: String, url: String) async throws
}

public protocol AuthActionService: AuthService {
    func signIn(email: String, password: String) async throws -> String
    func signUp(
        email: String,
        password: String,
        displayName: String,
        currency: String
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
    func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal?) async throws
    func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws
    func deleteRecurringRule(userId: String, ruleId: String) async throws
    func createRecurringRule(userId: String, rule: RecurringRule) async throws
    func updateRecurringRule(userId: String, rule: RecurringRule) async throws
    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws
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

public protocol CategoryService {
    func loadCategories(userId: String) async throws -> [SpendCategory]
    func addCategory(_ category: SpendCategory) async throws
    func updateCategory(_ category: SpendCategory) async throws
    func archiveCategory(userId: String, categoryId: String) async throws
    func restoreCategory(userId: String, categoryId: String) async throws
    func seedDefaultCategories(userId: String) async throws
}

public protocol GoalsService {
    func activeGoalsCount(userId: String) async throws -> Int
}

public protocol GoalsDataService: GoalsService {
    func loadGoals(userId: String) async throws -> [SavingsGoal]
    func addGoal(_ goal: SavingsGoal) async throws
    func updateGoal(_ goal: SavingsGoal) async throws
    func deleteGoal(userId: String, goalId: String) async throws
    func addSavings(userId: String, goalId: String, amount: Decimal) async throws
}
