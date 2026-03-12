import Foundation

@MainActor
public final class AppBootstrapper {
    private let stateStore: AppStateStore
    private let authService: AuthService
    private let expensesService: ExpensesService
    private let recurringService: RecurringService
    private let budgetService: BudgetService
    private let goalsService: GoalsService

    public private(set) var snapshot: StartupSnapshot?

    public init(
        stateStore: AppStateStore,
        authService: AuthService,
        expensesService: ExpensesService,
        recurringService: RecurringService,
        budgetService: BudgetService,
        goalsService: GoalsService
    ) {
        self.stateStore = stateStore
        self.authService = authService
        self.expensesService = expensesService
        self.recurringService = recurringService
        self.budgetService = budgetService
        self.goalsService = goalsService
    }

    public func bootstrap(month: String) async {
        stateStore.setPhase(.authLoading)

        do {
            guard let userId = try await authService.currentUserId() else {
                snapshot = nil
                stateStore.setPhase(.authRequired)
                return
            }

            stateStore.setPhase(.dataLoading)
            try await recurringService.autoPost(userId: userId, month: month)

            async let profile = authService.loadProfile(userId: userId)
            async let expenses = expensesService.expenses(userId: userId, month: month)
            async let recurringRules = recurringService.recurringRules(userId: userId)
            async let monthlyBudget = budgetService.monthlyBudget(userId: userId, month: month)
            async let goalsCount = goalsService.activeGoalsCount(userId: userId)

            let loadedProfile = try await profile
            let loadedExpenses = try await expenses
            let loadedRecurringRules = try await recurringRules
            let loadedBudget = try await monthlyBudget
            let loadedGoalsCount = try await goalsCount

            snapshot = StartupSnapshot(
                userId: userId,
                profile: loadedProfile,
                month: month,
                expensesCount: loadedExpenses.count,
                recurringCount: loadedRecurringRules.count,
                activeGoalsCount: loadedGoalsCount,
                monthlyBudget: loadedBudget
            )

            stateStore.setPhase(.ready)
        } catch {
            snapshot = nil
            stateStore.fail(Self.userFacingMessage(from: error))
        }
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

        return "Failed to initialize app data."
    }
}
