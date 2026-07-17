import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
struct AppBootstrapperTests {
    /// A clean, isolated defaults store per test so the launch profile cache
    /// can't leak between tests (which would change phase expectations).
    private func isolatedDefaults() -> UserDefaults {
        UserDefaults(suiteName: "test.bootstrap.\(UUID().uuidString)")!
    }

    @Test
    func unauthenticatedUserTransitionsToAuthRequired() async {
        let state = AppStateStore()
        let auth = AuthServiceStub(
            currentUserIdHandler: { nil },
            loadProfileHandler: { _ in
                Issue.record("loadProfile should not be called when user is unauthenticated")
                return UserProfile(id: "x", displayName: "x", email: "x", currency: "USD")
            }
        )

        let bootstrapper = AppBootstrapper(
            stateStore: state,
            authService: auth,
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in [] }),
            recurringService: RecurringServiceStub(recurringRulesHandler: { _ in [] }),
            budgetService: BudgetServiceStub(budgetHandler: { _, _ in nil }),
            goalsService: GoalsServiceStub(goalsHandler: { _ in 0 }),
            userDefaults: isolatedDefaults()
        )

        await bootstrapper.bootstrap(month: "2026-03")

        #expect(state.phase == .authRequired)
        #expect(bootstrapper.snapshot == nil)
    }

    @Test
    func authenticatedUserTransitionsToReadyWithSessionSnapshot() async {
        let state = AppStateStore()
        let profile = UserProfile(
            id: "u1",
            displayName: "Daksh",
            email: "daksh@example.com",
            currency: "USD"
        )

        let bootstrapper = AppBootstrapper(
            stateStore: state,
            authService: AuthServiceStub(
                currentUserIdHandler: { "u1" },
                loadProfileHandler: { _ in profile }
            ),
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in
                Issue.record("Startup should not block on expenses")
                return []
            }),
            recurringService: RecurringServiceStub(recurringRulesHandler: { _ in
                Issue.record("Startup should not block on recurring rules")
                return []
            }),
            budgetService: BudgetServiceStub(budgetHandler: { _, _ in
                Issue.record("Startup should not block on budget")
                return nil
            }),
            goalsService: GoalsServiceStub(goalsHandler: { _ in
                Issue.record("Startup should not block on goals")
                return 0
            }),
            userDefaults: isolatedDefaults()
        )

        await bootstrapper.bootstrap(month: "2026-03")

        #expect(state.phase == .ready)
        #expect(bootstrapper.snapshot?.userId == "u1")
        #expect(bootstrapper.snapshot?.profile == profile)
        #expect(bootstrapper.snapshot?.month == "2026-03")
    }

    @Test
    func profileFailureTransitionsToErrorPhase() async {
        let state = AppStateStore()

        let bootstrapper = AppBootstrapper(
            stateStore: state,
            authService: AuthServiceStub(
                currentUserIdHandler: { "u1" },
                loadProfileHandler: { _ in
                    throw StubError.forced
                }
            ),
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in [] }),
            recurringService: RecurringServiceStub(recurringRulesHandler: { _ in [] }),
            budgetService: BudgetServiceStub(budgetHandler: { _, _ in nil }),
            goalsService: GoalsServiceStub(goalsHandler: { _ in 0 }),
            userDefaults: isolatedDefaults()
        )

        await bootstrapper.bootstrap(month: "2026-03")

        if case let .error(message) = state.phase {
            #expect(message == "Forced startup failure")
        } else {
            Issue.record("Expected .error phase after failing bootstrap")
        }

        #expect(bootstrapper.snapshot == nil)
    }

    @Test
    func nonCoreStartupServicesAreDeferred() async {
        let state = AppStateStore()
        let profile = UserProfile(
            id: "u1",
            displayName: "Daksh",
            email: "daksh@example.com",
            currency: "USD"
        )

        let bootstrapper = AppBootstrapper(
            stateStore: state,
            authService: AuthServiceStub(
                currentUserIdHandler: { "u1" },
                loadProfileHandler: { _ in profile }
            ),
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in [] }),
            recurringService: RecurringServiceStub(
                recurringRulesHandler: { _ in
                    Issue.record("Startup should defer recurring rules")
                    return []
                },
                autoPostHandler: { _, _ in
                    Issue.record("Startup should defer recurring auto-post")
                }
            ),
            budgetService: BudgetServiceStub(budgetHandler: { _, _ in
                Issue.record("Startup should defer budget")
                return nil
            }),
            goalsService: GoalsServiceStub(goalsHandler: { _ in
                Issue.record("Startup should defer goals")
                return 0
            }),
            userDefaults: isolatedDefaults()
        )

        await bootstrapper.bootstrap(month: "2026-03")

        #expect(state.phase == .ready)
        #expect(bootstrapper.snapshot?.userId == "u1")
        #expect(bootstrapper.snapshot?.expensesCount == 0)
        #expect(bootstrapper.snapshot?.recurringCount == 0)
        #expect(bootstrapper.snapshot?.activeGoalsCount == 0)
        #expect(bootstrapper.snapshot?.monthlyBudget == nil)
    }

    @Test
    func cachedProfileServesInstantlyOnNextLaunch() async {
        // Shared store across the two "launches" so the cache persists.
        let defaults = isolatedDefaults()
        let profile = UserProfile(
            id: "u1",
            displayName: "Daksh",
            email: "daksh@example.com",
            currency: "USD"
        )

        // First launch: cold, blocking load — populates the cache.
        let firstState = AppStateStore()
        let first = AppBootstrapper(
            stateStore: firstState,
            authService: AuthServiceStub(
                currentUserIdHandler: { "u1" },
                loadProfileHandler: { _ in profile }
            ),
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in [] }),
            recurringService: RecurringServiceStub(recurringRulesHandler: { _ in [] }),
            budgetService: BudgetServiceStub(budgetHandler: { _, _ in nil }),
            goalsService: GoalsServiceStub(goalsHandler: { _ in 0 }),
            userDefaults: defaults
        )
        await first.bootstrap(month: "2026-03")
        #expect(firstState.phase == .ready)

        // Second launch: cache hit → ready immediately, even though the network
        // profile fetch now fails (background refresh failure is swallowed).
        let secondState = AppStateStore()
        let second = AppBootstrapper(
            stateStore: secondState,
            authService: AuthServiceStub(
                currentUserIdHandler: { "u1" },
                loadProfileHandler: { _ in throw StubError.forced }
            ),
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in [] }),
            recurringService: RecurringServiceStub(recurringRulesHandler: { _ in [] }),
            budgetService: BudgetServiceStub(budgetHandler: { _, _ in nil }),
            goalsService: GoalsServiceStub(goalsHandler: { _ in 0 }),
            userDefaults: defaults
        )
        await second.bootstrap(month: "2026-04")

        #expect(secondState.phase == .ready)
        #expect(second.snapshot?.userId == "u1")
        #expect(second.snapshot?.profile == profile)
        #expect(second.snapshot?.month == "2026-04")
    }
}
