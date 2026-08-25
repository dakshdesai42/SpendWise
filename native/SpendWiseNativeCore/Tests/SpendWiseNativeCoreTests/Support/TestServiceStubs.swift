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
    var updateProfileHandler: (String, String, String, String?) async throws -> ProfileUpdateResult = { userId, displayName, email, _ in
        ProfileUpdateResult(
            profile: UserProfile(id: userId, displayName: displayName, email: email, currency: "USD")
        )
    }
    var signOutHandler: () async throws -> Void = {}
    var signInHandler: (String, String) async throws -> String = { _, _ in "user-1" }
    var signUpHandler: (String, String, String, String) async throws -> String = { _, _, _, _ in "user-1" }
    var sendPasswordResetHandler: (String) async throws -> Void = { _ in }
    var signInWithAppleHandler: (String, String, String?, String?) async throws -> String = { _, _, _, _ in "user-1" }
    var updateCurrencyHandler: (String, String) async throws -> Void = { _, _ in }
    var updatePasswordHandler: (String, String) async throws -> Void = { _, _ in }
    var deleteAccountHandler: (String, String) async throws -> Void = { _, _ in }

    func currentUserId() async throws -> String? {
        try await currentUserIdHandler()
    }

    func loadProfile(userId: String) async throws -> UserProfile {
        try await loadProfileHandler(userId)
    }

    func updateProfile(
        userId: String,
        displayName: String,
        email: String,
        currentPassword: String?
    ) async throws -> ProfileUpdateResult {
        try await updateProfileHandler(userId, displayName, email, currentPassword)
    }

    func updateCurrency(userId: String, currency: String) async throws {
        try await updateCurrencyHandler(userId, currency)
    }

    func updatePassword(currentPassword: String, newPassword: String) async throws {
        try await updatePasswordHandler(currentPassword, newPassword)
    }

    func deleteAccount(userId: String, currentPassword: String) async throws {
        try await deleteAccountHandler(userId, currentPassword)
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
        currency: String
    ) async throws -> String {
        try await signUpHandler(email, password, displayName, currency)
    }

    func sendPasswordReset(email: String) async throws {
        try await sendPasswordResetHandler(email)
    }

    func signInWithApple(
        idToken: String,
        rawNonce: String,
        displayName: String?,
        email: String?
    ) async throws -> String {
        try await signInWithAppleHandler(idToken, rawNonce, displayName, email)
    }
}

struct ExpensesServiceStub: ExpensesService {
    var expensesHandler: (String, String) async throws -> [Expense]
    var monthlySummaryHandler: ((String, String) async throws -> MonthlySummary)?
    var addExpenseHandler: (Expense) async throws -> Void = { _ in }
    var updateExpenseHandler: (Expense) async throws -> Void = { _ in }
    var deleteExpenseHandler: (String, String, String) async throws -> Void = { _, _, _ in }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        try await expensesHandler(userId, month)
    }

    func monthlySummary(userId: String, month: String) async throws -> MonthlySummary {
        if let monthlySummaryHandler {
            return try await monthlySummaryHandler(userId, month)
        }
        // Mirrors the production services: no session, so summarise in the
        // month's own currency and let the caller reconcile.
        let monthExpenses = try await expenses(userId: userId, month: month)
        guard let currency = ExpenseSummaryCalculator.dominantCurrency(of: monthExpenses) else {
            return .empty
        }
        return ExpenseSummaryCalculator.summarize(monthExpenses, homeCurrency: currency)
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
    var markOccurrencePaidHandler: (String, UpcomingBill) async throws -> Void = { _, _ in }
    var skipOccurrenceHandler: (String, String, Date) async throws -> Void = { _, _, _ in }
    var deleteRecurringRuleHandler: (String, String) async throws -> Void = { _, _ in }
    var createRecurringRuleHandler: (String, RecurringRule) async throws -> Void = { _, _ in }
    var updateRecurringRuleHandler: (String, RecurringRule) async throws -> Void = { _, _ in }
    var setRecurringRuleActiveHandler: (String, String, Bool) async throws -> Void = { _, _, _ in }

    func recurringRules(userId: String) async throws -> [RecurringRule] {
        try await recurringRulesHandler(userId)
    }

    func autoPost(userId: String, month: String) async throws {
        try await autoPostHandler(userId, month)
    }

    func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal? = nil) async throws {
        try await markOccurrencePaidHandler(userId, bill)
    }

    func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws {
        try await skipOccurrenceHandler(userId, recurringRuleId, dueDate)
    }

    func deleteRecurringRule(userId: String, ruleId: String) async throws {
        try await deleteRecurringRuleHandler(userId, ruleId)
    }

    func createRecurringRule(userId: String, rule: RecurringRule) async throws {
        try await createRecurringRuleHandler(userId, rule)
    }

    func updateRecurringRule(userId: String, rule: RecurringRule) async throws {
        try await updateRecurringRuleHandler(userId, rule)
    }

    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws {
        try await setRecurringRuleActiveHandler(userId, ruleId, isActive)
    }
}

struct RecurringServiceWithSkipsStub: RecurringService, RecurringSkipService {
    var recurringRulesHandler: (String) async throws -> [RecurringRule]
    var autoPostHandler: (String, String) async throws -> Void = { _, _ in }
    var markOccurrencePaidHandler: (String, UpcomingBill) async throws -> Void = { _, _ in }
    var skipOccurrenceHandler: (String, String, Date) async throws -> Void = { _, _, _ in }
    var deleteRecurringRuleHandler: (String, String) async throws -> Void = { _, _ in }
    var createRecurringRuleHandler: (String, RecurringRule) async throws -> Void = { _, _ in }
    var updateRecurringRuleHandler: (String, RecurringRule) async throws -> Void = { _, _ in }
    var setRecurringRuleActiveHandler: (String, String, Bool) async throws -> Void = { _, _, _ in }
    var skippedKeysHandler: (String, Date, Int) async throws -> Set<String> = { _, _, _ in [] }

    func recurringRules(userId: String) async throws -> [RecurringRule] {
        try await recurringRulesHandler(userId)
    }

    func autoPost(userId: String, month: String) async throws {
        try await autoPostHandler(userId, month)
    }

    func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal? = nil) async throws {
        try await markOccurrencePaidHandler(userId, bill)
    }

    func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws {
        try await skipOccurrenceHandler(userId, recurringRuleId, dueDate)
    }

    func deleteRecurringRule(userId: String, ruleId: String) async throws {
        try await deleteRecurringRuleHandler(userId, ruleId)
    }

    func createRecurringRule(userId: String, rule: RecurringRule) async throws {
        try await createRecurringRuleHandler(userId, rule)
    }

    func updateRecurringRule(userId: String, rule: RecurringRule) async throws {
        try await updateRecurringRuleHandler(userId, rule)
    }

    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws {
        try await setRecurringRuleActiveHandler(userId, ruleId, isActive)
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

struct GoalsDataServiceStub: GoalsDataService {
    var goalsHandler: (String) async throws -> Int = { _ in 0 }
    var loadGoalsHandler: (String) async throws -> [SavingsGoal] = { _ in [] }
    var addGoalHandler: (SavingsGoal) async throws -> Void = { _ in }
    var updateGoalHandler: (SavingsGoal) async throws -> Void = { _ in }
    var deleteGoalHandler: (String, String) async throws -> Void = { _, _ in }
    var addSavingsHandler: (String, String, Decimal) async throws -> Void = { _, _, _ in }

    func activeGoalsCount(userId: String) async throws -> Int {
        try await goalsHandler(userId)
    }

    func loadGoals(userId: String) async throws -> [SavingsGoal] {
        try await loadGoalsHandler(userId)
    }

    func addGoal(_ goal: SavingsGoal) async throws {
        try await addGoalHandler(goal)
    }

    func updateGoal(_ goal: SavingsGoal) async throws {
        try await updateGoalHandler(goal)
    }

    func deleteGoal(userId: String, goalId: String) async throws {
        try await deleteGoalHandler(userId, goalId)
    }

    func addSavings(userId: String, goalId: String, amount: Decimal) async throws {
        try await addSavingsHandler(userId, goalId, amount)
    }
}

struct CategoryServiceStub: CategoryService {
    var loadCategoriesHandler: (String) async throws -> [SpendCategory] = { _ in [] }
    var addCategoryHandler: (SpendCategory) async throws -> Void = { _ in }
    var updateCategoryHandler: (SpendCategory) async throws -> Void = { _ in }
    var archiveCategoryHandler: (String, String) async throws -> Void = { _, _ in }
    var restoreCategoryHandler: (String, String) async throws -> Void = { _, _ in }
    var seedDefaultCategoriesHandler: (String) async throws -> Void = { _ in }

    func loadCategories(userId: String) async throws -> [SpendCategory] {
        try await loadCategoriesHandler(userId)
    }

    func addCategory(_ category: SpendCategory) async throws {
        try await addCategoryHandler(category)
    }

    func updateCategory(_ category: SpendCategory) async throws {
        try await updateCategoryHandler(category)
    }

    func archiveCategory(userId: String, categoryId: String) async throws {
        try await archiveCategoryHandler(userId, categoryId)
    }

    func restoreCategory(userId: String, categoryId: String) async throws {
        try await restoreCategoryHandler(userId, categoryId)
    }

    func seedDefaultCategories(userId: String) async throws {
        try await seedDefaultCategoriesHandler(userId)
    }
}

struct ProfilePhotoServiceStub: ProfilePhotoService {
    var uploadHandler: (String, Data) async throws -> String = { userId, _ in
        "https://example.com/photos/\(userId).jpg"
    }
    var updateURLHandler: (String, String) async throws -> Void = { _, _ in }

    func uploadProfilePhoto(userId: String, imageData: Data) async throws -> String {
        try await uploadHandler(userId, imageData)
    }

    func updatePhotoURL(userId: String, url: String) async throws {
        try await updateURLHandler(userId, url)
    }
}
