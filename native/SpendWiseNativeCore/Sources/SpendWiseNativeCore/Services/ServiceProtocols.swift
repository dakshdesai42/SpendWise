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

/// Proof of the user's identity required to delete an account.
/// Firebase requires a *recent* sign-in for destructive operations, so the
/// delete flow re-authenticates with one of these before deleting.
public enum AccountDeletionCredential: Equatable, Sendable {
    /// Email/password accounts: the current password.
    case password(String)
    /// Sign in with Apple accounts: a fresh Apple authorization.
    /// `authorizationCode` lets the backend revoke the Apple token, which
    /// Apple requires when deleting accounts that used Sign in with Apple.
    case apple(idToken: String, rawNonce: String, authorizationCode: String?)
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
    func deleteAccount(userId: String, credential: AccountDeletionCredential) async throws
    func signOut() async throws
}

public extension AuthService {
    /// Default keeps existing implementations (previews, tests) compiling.
    /// Password credentials forward to the legacy entry point; Apple
    /// deletion requires an implementation that can re-authenticate with
    /// Apple (the production Firebase service overrides this).
    func deleteAccount(userId: String, credential: AccountDeletionCredential) async throws {
        switch credential {
        case .password(let currentPassword):
            try await deleteAccount(userId: userId, currentPassword: currentPassword)
        case .apple:
            throw NSError(
                domain: "AuthService",
                code: 501,
                userInfo: [NSLocalizedDescriptionKey: "Deleting Apple-linked accounts isn't available in this build."]
            )
        }
    }
}

public protocol ProfilePhotoService {
    func uploadProfilePhoto(userId: String, imageData: Data) async throws -> String
    func updatePhotoURL(userId: String, url: String) async throws
}

public protocol GroupPhotoService {
    /// Uploads a Split group's cover photo and returns its download URL.
    func uploadGroupPhoto(groupId: String, imageData: Data) async throws -> String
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

    /// Sign in with Apple. Implementations exchange the Apple identity token
    /// for a session and must bootstrap the user profile on first sign-in.
    /// `displayName`/`email` are only non-nil on the very first authorization
    /// (Apple never provides them again).
    func signInWithApple(
        idToken: String,
        rawNonce: String,
        displayName: String?,
        email: String?
    ) async throws -> String

    /// Persists the logging streak to the user's profile document.
    func updateStreak(userId: String, streak: StreakState) async throws
}

public extension AuthActionService {
    /// Default no-op keeps existing implementations (previews, tests)
    /// compiling; production overrides with a Firestore write.
    func updateStreak(userId: String, streak: StreakState) async throws {}

    /// Default keeps existing implementations (previews, tests) compiling;
    /// production services override with a real token exchange.
    func signInWithApple(
        idToken: String,
        rawNonce: String,
        displayName: String?,
        email: String?
    ) async throws -> String {
        throw NSError(
            domain: "AuthActionService",
            code: 501,
            userInfo: [NSLocalizedDescriptionKey: "Sign in with Apple isn't available in this build."]
        )
    }
}

public protocol ExpensesService {
    func expenses(userId: String, month: String) async throws -> [Expense]
    func monthlySummary(userId: String, month: String) async throws -> MonthlySummary
    func addExpense(_ expense: Expense) async throws
    func updateExpense(_ expense: Expense) async throws
    func deleteExpense(userId: String, expenseId: String, month: String) async throws
}

public extension ExpensesService {
    /// Default keeps previews/tests/in-memory stores simple. Production services
    /// should override this with an aggregate read so dashboard charts do not
    /// fan out over full expense documents.
    func monthlySummary(userId: String, month: String) async throws -> MonthlySummary {
        let monthExpenses = try await expenses(userId: userId, month: month)
        return ExpenseSummaryCalculator.summarize(monthExpenses)
    }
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
    /// Records that an occurrence is already covered by a manually logged
    /// expense (e.g. the expense the user toggled "recurring" on), so
    /// auto-posting and the Bills list never double it.
    func recordOccurrenceCovered(userId: String, recurringRuleId: String, dueDate: Date) async throws
}

public extension RecurringService {
    /// Default no-op keeps in-memory stores and test stubs simple; the
    /// Firestore service overrides this with a "paid" skip marker.
    func recordOccurrenceCovered(userId: String, recurringRuleId: String, dueDate: Date) async throws {}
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
