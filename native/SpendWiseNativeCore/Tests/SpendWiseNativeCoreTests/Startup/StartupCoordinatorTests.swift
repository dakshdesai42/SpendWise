import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
struct StartupCoordinatorTests {
    @Test
    func startUsesProvidedMonth() async {
        let state = AppStateStore()
        let bootstrapper = AppBootstrapper(
            stateStore: state,
            authService: AuthServiceStub(
                currentUserIdHandler: { nil },
                loadProfileHandler: { _ in
                    UserProfile(id: "unused", displayName: "", email: "", currency: "USD")
                }
            ),
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in [] }),
            recurringService: RecurringServiceStub(recurringRulesHandler: { _ in [] }),
            budgetService: BudgetServiceStub(budgetHandler: { _, _ in nil }),
            goalsService: GoalsServiceStub(goalsHandler: { _ in 0 })
        , snapshotStore: SnapshotStore.temporary())
        let coordinator = StartupCoordinator(bootstrapper: bootstrapper)

        await coordinator.start(month: "2030-12")

        #expect(coordinator.lastStartedMonth == "2030-12")
        #expect(state.phase == .authRequired)
    }

    @Test
    func startDerivesCurrentMonthWhenNotProvided() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2028, month: 7, day: 9))!

        let state = AppStateStore()
        let bootstrapper = AppBootstrapper(
            stateStore: state,
            authService: AuthServiceStub(
                currentUserIdHandler: { nil },
                loadProfileHandler: { _ in
                    UserProfile(id: "unused", displayName: "", email: "", currency: "USD")
                }
            ),
            expensesService: ExpensesServiceStub(expensesHandler: { _, _ in [] }),
            recurringService: RecurringServiceStub(recurringRulesHandler: { _ in [] }),
            budgetService: BudgetServiceStub(budgetHandler: { _, _ in nil }),
            goalsService: GoalsServiceStub(goalsHandler: { _ in 0 })
        , snapshotStore: SnapshotStore.temporary())

        let coordinator = StartupCoordinator(bootstrapper: bootstrapper)
        await coordinator.start(now: now, calendar: calendar)

        #expect(coordinator.lastStartedMonth == "2028-07")
    }
}
