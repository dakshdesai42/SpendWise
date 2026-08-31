import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Fakes
//
// The point of the container is that the whole object graph can be built
// without Firebase and without SwiftUI. These are the smallest services that
// satisfy the protocols.

private final class FakeAuthService: AuthActionService, @unchecked Sendable {
    var userId: String?
    func currentUserId() async throws -> String? { userId }
    func loadProfile(userId: String) async throws -> UserProfile {
        UserProfile(id: userId, displayName: "Test", email: "t@example.com", currency: "USD")
    }
    func updateProfile(
        userId: String, displayName: String, email: String, currentPassword: String?
    ) async throws -> ProfileUpdateResult {
        ProfileUpdateResult(profile: try await loadProfile(userId: userId))
    }
    func updateCurrency(userId: String, currency: String) async throws {}
    func updatePassword(currentPassword: String, newPassword: String) async throws {}
    func deleteAccount(userId: String, currentPassword: String) async throws {}
    func signOut() async throws {}
    func signIn(email: String, password: String) async throws -> String { "u1" }
    func signUp(email: String, password: String, displayName: String, currency: String) async throws -> String { "u1" }
    func sendPasswordReset(email: String) async throws {}
}

private final class FakeExpensesService: ExpensesService, @unchecked Sendable {
    private(set) var observeCount = 0
    private(set) var cancelCount = 0

    func expenses(userId: String, month: String) async throws -> [Expense] { [] }
    func addExpense(_ expense: Expense) async throws {}
    func updateExpense(_ expense: Expense) async throws {}
    func deleteExpense(userId: String, expenseId: String, month: String) async throws {}

    func observeExpenses(
        userId: String,
        month: String,
        onUpdate: @escaping ([Expense]) -> Void,
        onError: @escaping (String) -> Void
    ) -> LiveSubscription? {
        observeCount += 1
        return ClosureLiveSubscription { [weak self] in self?.cancelCount += 1 }
    }
}

private final class FakeRecurringService: RecurringService, RecurringSkipService, @unchecked Sendable {
    func recurringRules(userId: String) async throws -> [RecurringRule] { [] }
    func autoPost(userId: String, month: String) async throws {}
    func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal?) async throws {}
    func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws {}
    func deleteRecurringRule(userId: String, ruleId: String) async throws {}
    func createRecurringRule(userId: String, rule: RecurringRule) async throws {}
    func updateRecurringRule(userId: String, rule: RecurringRule) async throws {}
    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws {}
    func skippedOccurrenceKeys(userId: String, from startDate: Date, daysAhead: Int) async throws -> Set<String> { [] }
}

private final class FakeBudgetService: BudgetDataService, @unchecked Sendable {
    func monthlyBudget(userId: String, month: String) async throws -> Decimal? { nil }
    func loadBudget(userId: String, month: String) async throws -> BudgetData? { nil }
    func saveBudget(userId: String, month: String, budget: BudgetData) async throws {}
    func deleteBudget(userId: String, month: String) async throws {}
}

private final class FakeGoalsService: GoalsDataService, @unchecked Sendable {
    func activeGoalsCount(userId: String) async throws -> Int { 0 }
    func loadGoals(userId: String) async throws -> [SavingsGoal] { [] }
    func addGoal(_ goal: SavingsGoal) async throws {}
    func updateGoal(_ goal: SavingsGoal) async throws {}
    func deleteGoal(userId: String, goalId: String) async throws {}
    func addSavings(userId: String, goalId: String, amount: Decimal) async throws {}
}

private final class FakeCategoryService: CategoryService, @unchecked Sendable {
    func loadCategories(userId: String) async throws -> [SpendCategory] { [] }
    func addCategory(_ category: SpendCategory) async throws {}
    func updateCategory(_ category: SpendCategory) async throws {}
    func archiveCategory(userId: String, categoryId: String) async throws {}
    func restoreCategory(userId: String, categoryId: String) async throws {}
    func seedDefaultCategories(userId: String) async throws {}
}

private final class FakeSplitService: SplitService, @unchecked Sendable {
    var friendsResult: [SplitFriend] = []
    var expensesResult: [SplitExpense] = []
    var settlementsResult: [SplitSettlement] = []
    var groupsResult: [SplitGroup] = []
    var mutedGroupIdsResult: [String] = []
    var memberProfilesResult: [SplitMemberProfile] = []
    var searchResults: [SplitFriend] = []
    var isOffline = false
    private(set) var observedUserIds: [String] = []
    private(set) var observedGroupIds: [String] = []
    private(set) var userCancelCount = 0
    private(set) var groupCancelCount = 0

    func friends(userId: String) async throws -> [SplitFriend] { friendsResult }
    func sendFriendRequest(userId: String, email: String) async throws -> SplitFriend {
        SplitFriend(friendUid: "f", displayName: "F", email: email, status: .outgoing)
    }
    func sendFriendRequest(userId: String, friendUid: String) async throws -> SplitFriend {
        SplitFriend(friendUid: friendUid, displayName: "F", email: "f@example.com", status: .outgoing)
    }
    func respondToFriendRequest(userId: String, friendUid: String, accept: Bool) async throws {}
    func removeFriend(userId: String, friendUid: String) async throws {}
    func searchUsers(matching query: String, excluding userId: String) async throws -> [SplitFriend] {
        searchResults
    }
    func splitExpenses(userId: String) async throws -> [SplitExpense] { expensesResult }
    func addSplitExpense(_ expense: SplitExpense) async throws {
        if isOffline { throw URLError(.notConnectedToInternet) }
    }
    func deleteSplitExpense(id: String) async throws {}
    func settlements(userId: String) async throws -> [SplitSettlement] { settlementsResult }
    func addSettlement(_ settlement: SplitSettlement) async throws {}
    func groups(userId: String) async throws -> [SplitGroup] { groupsResult }
    func createGroup(_ group: SplitGroup) async throws {}
    func deleteGroup(id: String) async throws {}
    func mutedGroupIds(userId: String) async throws -> [String] { mutedGroupIdsResult }
    func memberProfiles(uids: [String]) async throws -> [SplitMemberProfile] {
        memberProfilesResult.filter { uids.contains($0.uid) }
    }

    func observeUserSplitData(
        userId: String,
        onUpdate: @escaping (SplitUserRealtimeUpdate) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription? {
        observedUserIds.append(userId)
        return FakeSplitSubscription { [weak self] in self?.userCancelCount += 1 }
    }

    func observeGroupActivity(
        userId: String,
        groupId: String,
        onUpdate: @escaping (SplitGroupRealtimeSnapshot) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription? {
        observedGroupIds.append(groupId)
        return FakeSplitSubscription { [weak self] in self?.groupCancelCount += 1 }
    }
}

private final class FakeSplitSubscription: SplitRealtimeSubscription, @unchecked Sendable {
    private let lock = NSLock()
    private var onCancel: (() -> Void)?

    init(onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
    }

    func cancel() {
        lock.lock()
        let action = onCancel
        onCancel = nil
        lock.unlock()
        action?()
    }
}

@MainActor
private func makeServices(
    expenses: FakeExpensesService = FakeExpensesService(),
    categories: (any CategoryService)? = nil,
    split: (any SplitService)? = nil
) -> AppServices {
    AppServices(
        auth: FakeAuthService(),
        expenses: expenses,
        recurring: FakeRecurringService(),
        budget: FakeBudgetService(),
        goals: FakeGoalsService(),
        categories: categories,
        split: split
    )
}

// MARK: - Tests

@Suite("App container")
@MainActor
struct AppContainerTests {

    @Test("Sync status separates durable and memory-only pending writes")
    func syncStatusAggregatesDurabilityByDomain() {
        let center = SyncStatusCenter()

        center.reportPendingOffline(3, memoryOnlyCount: 1, domain: "split")
        center.reportPendingOffline(2, memoryOnlyCount: 2, domain: "expenses")

        #expect(center.pendingOfflineCount == 5)
        #expect(center.pendingMemoryOnlyCount == 3)

        // Updating one reporter replaces only that domain, and impossible
        // memory-only counts are clamped to its pending total.
        center.reportPendingOffline(1, memoryOnlyCount: 0, domain: "split")
        center.reportPendingOffline(1, memoryOnlyCount: 9, domain: "expenses")
        #expect(center.pendingOfflineCount == 2)
        #expect(center.pendingMemoryOnlyCount == 1)
    }

    @Test("The whole object graph builds without Firebase or SwiftUI")
    func buildsEverything() {
        let container = AppContainer(services: makeServices(), month: "2026-07")

        #expect(container.monthKey == "2026-07")
        #expect(container.expensesViewModel.month == "2026-07")
        #expect(container.budgetViewModel.month == "2026-07")
        #expect(container.stateStore.phase == .authLoading)
    }

    @Test("The bootstrapper and startup coordinator share one state store")
    func startupSharesOneStateStore() {
        let container = AppContainer(services: makeServices())

        container.stateStore.setPhase(.authRequired)
        #expect(container.stateStore.phase == .authRequired)
        // The coordinator was built over the same bootstrapper, so nothing
        // downstream can be looking at a second, stale store.
        #expect(container.startupCoordinator.lastStartedMonth == nil)
    }

    @Test("Optional backends produce optional view models, not crashes")
    func optionalServicesAreOptionalViewModels() {
        let withoutExtras = AppContainer(services: makeServices())
        #expect(withoutExtras.categoryViewModel == nil)
        #expect(withoutExtras.splitViewModel == nil)

        let withExtras = AppContainer(
            services: makeServices(categories: FakeCategoryService(), split: FakeSplitService())
        )
        #expect(withExtras.categoryViewModel != nil)
        #expect(withExtras.splitViewModel != nil)
    }

    @Test("Two containers do not share view models")
    func containersAreIndependent() {
        let first = AppContainer(services: makeServices())
        let second = AppContainer(services: makeServices())

        #expect(first.dashboardViewModel !== second.dashboardViewModel)
        #expect(first.stateStore !== second.stateStore)
    }

    @Test("The month flows into every month-scoped view model")
    func monthIsConsistent() {
        let container = AppContainer(services: makeServices(), month: "2025-01")

        #expect(container.expensesViewModel.month == "2025-01")
        #expect(container.budgetViewModel.month == "2025-01")
        #expect(container.monthKey == "2025-01")
    }

    /// Sign-out has to drop the previous account's live listeners, or the
    /// next account inherits them.
    @Test("Sign-out tears down the live feeds")
    func stopLiveUpdatesCancelsFeeds() async {
        let expenses = FakeExpensesService()
        let container = AppContainer(services: makeServices(expenses: expenses), month: "2026-07")

        container.dashboardViewModel.startLiveUpdates(userId: "u1", month: "2026-07")
        container.expensesViewModel.startLiveUpdates(userId: "u1", month: "2026-07")
        #expect(expenses.observeCount == 2)

        container.stopLiveUpdates()

        #expect(expenses.cancelCount == 2)
        #expect(!container.dashboardViewModel.isLive)
        #expect(!container.expensesViewModel.isLive)
    }

    @Test("Sign-out clears Split state and a second user can subscribe")
    func stopLiveUpdatesResetsSplitSession() async throws {
        let split = FakeSplitService()
        let group = SplitGroup(
            id: "old-group",
            name: "Old trip",
            memberUids: ["u1", "friend"],
            memberNames: ["u1": "Old user", "friend": "Friend"],
            createdBy: "u1",
            currency: "USD"
        )
        split.friendsResult = [
            SplitFriend(friendUid: "friend", displayName: "Friend", email: "f@example.com")
        ]
        split.groupsResult = [group]
        split.expensesResult = [
            SplitExpense(
                id: "expense", description: "Dinner", amount: 20, currency: "USD",
                paidBy: "u1", participants: ["u1", "friend"],
                splitAmounts: ["u1": 10, "friend": 10], groupId: group.id, createdBy: "u1"
            )
        ]
        split.settlementsResult = [
            SplitSettlement(
                id: "settlement", fromUid: "friend", toUid: "u1", amount: 2,
                currency: "USD", groupId: group.id, createdBy: "friend"
            )
        ]
        split.mutedGroupIdsResult = [group.id]
        split.memberProfilesResult = [
            SplitMemberProfile(uid: "friend", displayName: "Friend", photoURL: "https://example.com/f.jpg")
        ]
        split.searchResults = [
            SplitFriend(friendUid: "new", displayName: "New", email: "new@example.com")
        ]

        let container = AppContainer(services: makeServices(split: split))
        let viewModel = try #require(container.splitViewModel)
        await viewModel.load(userId: "u1")
        await viewModel.loadMemberProfiles(for: group)
        await viewModel.searchUsers(userId: "u1", query: "new")
        viewModel.startObservingGroup(userId: "u1", group: group)

        #expect(!viewModel.friends.isEmpty)
        #expect(!viewModel.expenses.isEmpty)
        #expect(!viewModel.friendBalances.isEmpty)
        #expect(viewModel.liveGroupId == group.id)
        #expect(split.observedUserIds == ["u1"])
        #expect(split.observedGroupIds == [group.id])

        container.stopLiveUpdates()

        #expect(split.userCancelCount == 1)
        #expect(split.groupCancelCount == 1)
        #expect(viewModel.liveGroupId == nil)
        #expect(viewModel.friends.isEmpty)
        #expect(viewModel.groups.isEmpty)
        #expect(viewModel.expenses.isEmpty)
        #expect(viewModel.settlements.isEmpty)
        #expect(viewModel.changeEvents.isEmpty)
        #expect(viewModel.friendBalances.isEmpty)
        #expect(viewModel.owedByCurrency.isEmpty)
        #expect(viewModel.oweByCurrency.isEmpty)
        #expect(viewModel.mutedGroupIds.isEmpty)
        #expect(viewModel.memberProfiles.isEmpty)
        #expect(viewModel.searchResults.isEmpty)

        split.friendsResult = []
        split.groupsResult = []
        split.expensesResult = []
        split.settlementsResult = []
        split.mutedGroupIdsResult = []
        await viewModel.load(userId: "u2")

        #expect(split.observedUserIds == ["u1", "u2"])
    }

    @Test("Reset keeps durable Split writes for their owner")
    func splitResetKeepsOfflineQueue() async {
        let split = FakeSplitService()
        split.isOffline = true
        let queue = SplitWriteQueue(testStorageKey: UUID().uuidString)
        let viewModel = SplitViewModel(
            service: split, makeId: { "queued-expense" }, writeQueue: queue
        , snapshotStore: SnapshotStore.temporary())

        let added = await viewModel.addExpense(
            userId: "u1", description: "Offline dinner", amount: 20, currency: "USD",
            paidBy: "u1", participants: ["u1", "friend"]
        )
        #expect(added)
        #expect(viewModel.isPendingSync("queued-expense"))
        #expect(await queue.pendingCount(userId: "u1") == 1)

        viewModel.resetSession()

        #expect(!viewModel.isPendingSync("queued-expense"))
        #expect(viewModel.expenses.isEmpty)
        #expect(await queue.pendingCount(userId: "u1") == 1)
    }

    @Test("A rejected offline Split write is not shown as saved")
    func rejectedOfflineWriteIsRolledBack() async {
        let split = FakeSplitService()
        split.isOffline = true
        let queue = SplitWriteQueue(testStorageKey: UUID().uuidString)
        let viewModel = SplitViewModel(
            service: split, makeId: { "rejected-expense" }, writeQueue: queue
        , snapshotStore: SnapshotStore.temporary())

        // The queue contract rejects an empty owner id.
        let added = await viewModel.addExpense(
            userId: "", description: "Dinner", amount: 20, currency: "USD",
            paidBy: "u1", participants: ["u1", "friend"]
        )

        #expect(!added)
        #expect(viewModel.expenses.isEmpty)
        #expect(!viewModel.isPendingSync("rejected-expense"))
        #expect(viewModel.errorMessage == "This couldn't be queued for sync. Try again when you're online.")
        #expect(await queue.pendingCount(userId: "") == 0)
    }

    @Test("A custom initial phase is respected")
    func initialPhaseIsConfigurable() {
        let container = AppContainer(services: makeServices(), initialPhase: .authRequired)
        #expect(container.stateStore.phase == .authRequired)
    }
}
