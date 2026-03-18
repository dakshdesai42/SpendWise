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
    func authenticatedUserTransitionsToReadyWithSnapshot() async {
        let state = AppStateStore()
        let profile = UserProfile(
            id: "u1",
            displayName: "Daksh",
            email: "daksh@example.com",
            currency: "USD"
        )

        let sampleExpense = Expense(
            id: "e1",
            userId: "u1",
            note: "Coffee",
            category: "food",
            amount: Decimal(string: "5.50")!,
            currency: "USD",
            date: Date(),
            type: .expense
        )

        let recurringRule = RecurringRule(
            id: "r1",
            userId: "u1",
            note: "Rent",
            amount: Decimal(string: "950")!,
            category: "rent",
            currency: "USD",
            frequency: .monthly,
            startDate: Date()
        )

        let bootstrapper = AppBootstrapper(
            stateStore: state,
            authService: AuthServiceStub(
                currentUserIdHandler: { "u1" },
                loadProfileHandler: { _ in profile }
            ),
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in [sampleExpense] }),
            recurringService: RecurringServiceStub(recurringRulesHandler: { _ in [recurringRule] }),
            budgetService: BudgetServiceStub(budgetHandler: { _, _ in Decimal(string: "1200")! }),
            goalsService: GoalsServiceStub(goalsHandler: { _ in 3 })
        )

        await bootstrapper.bootstrap(month: "2026-03")

        #expect(state.phase == .ready)
        #expect(bootstrapper.snapshot?.userId == "u1")
        #expect(bootstrapper.snapshot?.expensesCount == 1)
        #expect(bootstrapper.snapshot?.recurringCount == 1)
        #expect(bootstrapper.snapshot?.activeGoalsCount == 3)
        #expect(bootstrapper.snapshot?.monthlyBudget == Decimal(string: "1200")!)
    }

    @Test
    func serviceFailureTransitionsToErrorPhase() async {
        let state = AppStateStore()

        let bootstrapper = AppBootstrapper(
            stateStore: state,
            authService: AuthServiceStub(
                currentUserIdHandler: { "u1" },
                loadProfileHandler: { _ in
                    UserProfile(id: "u1", displayName: "Daksh", email: "daksh@example.com", currency: "USD")
                }
            ),
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in
                throw StubError.forced
            }),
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
    func nonCoreStartupFailuresStillReachReady() async {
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
                    throw StubError.forced
                },
                autoPostHandler: { _, _ in
                    throw StubError.forced
                }
            ),
            budgetService: BudgetServiceStub(budgetHandler: { _, _ in
                throw StubError.forced
            }),
            goalsService: GoalsServiceStub(goalsHandler: { _ in
                throw StubError.forced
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
