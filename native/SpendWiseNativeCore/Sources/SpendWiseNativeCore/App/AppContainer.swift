import Foundation

// MARK: - AppContainer
//
// The app's composition root: given a bundle of services, build the state
// store, the bootstrapper, and every long-lived view model, once, in one
// place.
//
// This used to live inside `NativeAppHostView.init` — roughly fifty lines of
// wiring in the initializer of a 2,700-line SwiftUI view, which meant the
// object graph could only be built by launching the UI. Here it is a plain
// type: a test can assemble the whole app over fakes and assert on it.
//
// Deliberately NOT lazy. Every one of these is built on launch anyway, and
// lazy construction inside a view's `@State` is how you end up with two
// instances of a view model and a bug that only reproduces on a cold start.

@MainActor
public final class AppContainer {
    public let services: AppServices
    /// The month the app opened on. Held so screens that build their own
    /// view models later agree with the ones built here.
    public let monthKey: String

    public let stateStore: AppStateStore
    public let bootstrapper: AppBootstrapper
    public let startupCoordinator: StartupCoordinator

    public let authViewModel: AuthFlowViewModel
    public let dashboardViewModel: DashboardViewModel
    public let expensesViewModel: ExpensesFeatureViewModel
    public let budgetViewModel: BudgetViewModel
    public let goalsViewModel: SavingsGoalViewModel
    public let recurringCenterViewModel: RecurringCenterViewModel

    /// Nil when the build has no category backend (the prototype store).
    public let categoryViewModel: CategoryViewModel?
    /// Nil outside Firebase builds — Split has no local backend.
    public let splitViewModel: SplitViewModel?

    /// - Parameters:
    ///   - eventBus: the app-wide mutation bus every view model listens on.
    ///   - snapshotStore: where cold-launch caches live.
    ///   - offlineQueue / splitWriteQueue: the parked-write queues.
    ///
    /// These four are REQUIRED, not defaulted to their `.shared` singletons.
    /// They used to default, and the defaults were invisible: a view model
    /// built anywhere silently joined process-global state. Under Swift
    /// Testing — which runs the whole suite concurrently in one process —
    /// that meant one test's expense mutation rewrote another's totals
    /// through the bus, and one test's cold-launch cache painted into
    /// another's assertions. The failures moved with scheduling rather than
    /// with the code, which is the most expensive kind to chase.
    ///
    /// This composition root is the ONE place `.shared` belongs, and it is
    /// the default here so the app's own call sites stay unchanged.
    public init(
        services: AppServices,
        month: String = MonthKeyFormatter.monthKey(for: Date()),
        initialPhase: AppPhase = .authLoading,
        eventBus: AppEventBus = .shared,
        snapshotStore: SnapshotStore = .shared,
        offlineQueue: OfflineExpenseMutationQueue = .shared,
        splitWriteQueue: SplitWriteQueue = .shared
    ) {
        self.services = services
        self.monthKey = month

        let stateStore = AppStateStore(initialPhase: initialPhase)
        let bootstrapper = AppBootstrapper(
            stateStore: stateStore,
            authService: services.auth,
            expensesService: services.expenses,
            recurringService: services.recurring,
            budgetService: services.budget,
            goalsService: services.goals,
            snapshotStore: snapshotStore
        )
        self.stateStore = stateStore
        self.bootstrapper = bootstrapper
        self.startupCoordinator = StartupCoordinator(bootstrapper: bootstrapper)

        self.authViewModel = AuthFlowViewModel(authService: services.auth)
        self.dashboardViewModel = DashboardViewModel(
            expensesService: services.expenses,
            recurringService: services.recurring,
            budgetService: services.budget,
            goalsService: services.goals,
            eventBus: eventBus,
            snapshotStore: snapshotStore
        )
        self.expensesViewModel = ExpensesFeatureViewModel(
            month: month,
            expensesService: services.expenses,
            recurringService: services.recurring,
            offlineQueue: offlineQueue
        )
        self.budgetViewModel = BudgetViewModel(
            month: month,
            budgetService: services.budget,
            expensesService: services.expenses,
            eventBus: eventBus
        )
        self.goalsViewModel = SavingsGoalViewModel(goalsService: services.goals)
        self.recurringCenterViewModel = RecurringCenterViewModel(recurringService: services.recurring)
        self.categoryViewModel = services.categories.map { CategoryViewModel(categoryService: $0) }
        self.splitViewModel = services.split.map {
            SplitViewModel(service: $0, writeQueue: splitWriteQueue, snapshotStore: snapshotStore)
        }
    }

    /// Tears down anything holding a live backend subscription. Call on
    /// sign-out, so a second account never inherits the first's listeners.
    ///
    public func stopLiveUpdates() {
        dashboardViewModel.stopLiveUpdates()
        expensesViewModel.stopLiveUpdates()
        splitViewModel?.resetSession()
    }
}
