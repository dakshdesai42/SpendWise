import Foundation

@MainActor
public final class AppBootstrapper {
    private let stateStore: AppStateStore
    private let authService: AuthService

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
            let loadedProfile = try await authService.loadProfile(userId: userId)

            snapshot = StartupSnapshot(
                userId: userId,
                profile: loadedProfile,
                month: month,
                expensesCount: 0,
                recurringCount: 0,
                activeGoalsCount: 0,
                monthlyBudget: nil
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
