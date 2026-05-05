import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
struct AppBootstrapperTests {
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
            goalsService: GoalsServiceStub(goalsHandler: { _ in 0 })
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
            })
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
            goalsService: GoalsServiceStub(goalsHandler: { _ in 0 })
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
            })
        )

        await bootstrapper.bootstrap(month: "2026-03")

        #expect(state.phase == .ready)
        #expect(bootstrapper.snapshot?.userId == "u1")
        #expect(bootstrapper.snapshot?.expensesCount == 0)
        #expect(bootstrapper.snapshot?.recurringCount == 0)
        #expect(bootstrapper.snapshot?.activeGoalsCount == 0)
        #expect(bootstrapper.snapshot?.monthlyBudget == nil)
    }
}
