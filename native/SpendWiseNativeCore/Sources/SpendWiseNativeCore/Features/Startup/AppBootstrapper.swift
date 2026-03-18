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
            await runNonCriticalTask {
                try await recurringService.autoPost(userId: userId, month: month)
            }

            async let profile = authService.loadProfile(userId: userId)
            async let expenses = expensesService.expenses(userId: userId, month: month)
            async let recurringRules = loadNonCritical(default: [RecurringRule]()) {
                try await recurringService.recurringRules(userId: userId)
            }
            async let monthlyBudget = loadNonCritical(default: Optional<Decimal>.none) {
                try await budgetService.monthlyBudget(userId: userId, month: month)
            }
            async let goalsCount = loadNonCritical(default: 0) {
                try await goalsService.activeGoalsCount(userId: userId)
            }

            let loadedProfile = try await profile
            let loadedExpenses = try await expenses
            let loadedRecurringRules = await recurringRules
            let loadedBudget = await monthlyBudget
            let loadedGoalsCount = await goalsCount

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

    private func runNonCriticalTask(_ operation: () async throws -> Void) async {
        do {
            try await operation()
        } catch {
            // Non-core bootstrap work should never block launch.
        }
    }

    private func loadNonCritical<T>(
        default fallback: T,
        _ operation: () async throws -> T
    ) async -> T {
        do {
            return try await operation()
        } catch {
            return fallback
        }
    }
}
