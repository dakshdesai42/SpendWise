import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Stub service

private final class SplitServiceStub: SplitService, @unchecked Sendable {
    var friendsResult: [SplitFriend] = []
    var expensesResult: [SplitExpense] = []
    var settlementsResult: [SplitSettlement] = []
    var addFriendResult: SplitFriend?
    var thrownError: Error?
    private(set) var addedExpenses: [SplitExpense] = []
    private(set) var addedSettlements: [SplitSettlement] = []
    private(set) var deletedExpenseIds: [String] = []
    private(set) var updatedExpenses: [SplitExpense] = []

    func friends(userId: String) async throws -> [SplitFriend] {
        if let thrownError { throw thrownError }
        return friendsResult
    }

    func sendFriendRequest(userId: String, email: String) async throws -> SplitFriend {
        if let thrownError { throw thrownError }
        if let addFriendResult { return addFriendResult }
        return SplitFriend(friendUid: "new", displayName: "New Friend", email: email, status: .outgoing)
    }

    func removeFriend(userId: String, friendUid: String) async throws {}

    var searchResults: [SplitFriend] = []
    private(set) var respondedRequests: [(friendUid: String, accept: Bool)] = []

    func sendFriendRequest(userId: String, friendUid: String) async throws -> SplitFriend {
        if let thrownError { throw thrownError }
        return SplitFriend(friendUid: friendUid, displayName: "Found Friend", email: "found@x.com", status: .outgoing)
    }

    func respondToFriendRequest(userId: String, friendUid: String, accept: Bool) async throws {
        if let thrownError { throw thrownError }
        respondedRequests.append((friendUid, accept))
    }

    func searchUsers(matching query: String, excluding userId: String) async throws -> [SplitFriend] {
        if let thrownError { throw thrownError }
        return searchResults
    }

    func splitExpenses(userId: String) async throws -> [SplitExpense] {
        if let thrownError { throw thrownError }
        return expensesResult
    }

    func addSplitExpense(_ expense: SplitExpense) async throws {
        if let thrownError { throw thrownError }
        addedExpenses.append(expense)
    }

    func deleteSplitExpense(id: String) async throws {
        deletedExpenseIds.append(id)
    }

    func updateSplitExpense(_ expense: SplitExpense) async throws {
        if let thrownError { throw thrownError }
        updatedExpenses.append(expense)
    }

    func settlements(userId: String) async throws -> [SplitSettlement] {
        if let thrownError { throw thrownError }
        return settlementsResult
    }

    var groupSettlementsResult: [SplitSettlement] = []

    func groupSettlements(groupId: String) async throws -> [SplitSettlement] {
        if let thrownError { throw thrownError }
        return groupSettlementsResult.filter { $0.groupId == groupId }
    }

    func addSettlement(_ settlement: SplitSettlement) async throws {
        if let thrownError { throw thrownError }
        addedSettlements.append(settlement)
    }

    var groupsResult: [SplitGroup] = []
    var memberProfilesResult: [SplitMemberProfile] = []
    private(set) var createdGroups: [SplitGroup] = []
    private(set) var deletedGroupIds: [String] = []
    private(set) var requestedMemberProfiles: [[String]] = []

    func groups(userId: String) async throws -> [SplitGroup] {
        if let thrownError { throw thrownError }
        return groupsResult
    }

    func createGroup(_ group: SplitGroup) async throws {
        if let thrownError { throw thrownError }
        createdGroups.append(group)
    }

    func deleteGroup(id: String) async throws {
        deletedGroupIds.append(id)
    }

    func memberProfiles(uids: [String]) async throws -> [SplitMemberProfile] {
        requestedMemberProfiles.append(uids)
        return memberProfilesResult.filter { uids.contains($0.uid) }
    }
}

// MARK: - Tests

@MainActor
struct SplitViewModelTests {
    @Test
    func loadComputesBalancesWithFriendNames() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "b", displayName: "Rohan", email: "r@x.com")]
        stub.expensesResult = [
            SplitExpense(
                id: "e1", description: "Dinner", amount: 40, currency: "USD",
                paidBy: "me", participants: ["me", "b"],
                splitAmounts: ["me": 20, "b": 20], createdBy: "me"
            )
        ]

        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        #expect(vm.friendBalances.count == 1)
        #expect(vm.friendBalances.first?.displayName == "Rohan")
        #expect(vm.friendBalances.first?.netBalance == 20)
        #expect(vm.totalOwedToYou == 20)
        #expect(vm.totalYouOwe == 0)
    }

    @Test
    func addExpenseWithEqualSplitWritesAndUpdatesBalances() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "b", displayName: "Rohan", email: "r@x.com")]
        let vm = SplitViewModel(service: stub, makeId: { "fixed-id" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let success = await vm.addExpense(
            userId: "me", description: "Groceries", amount: 50, currency: "USD",
            paidBy: "me", participants: ["me", "b"]
        )

        #expect(success)
        #expect(stub.addedExpenses.count == 1)
        #expect(stub.addedExpenses.first?.splitAmounts["b"] == 25)
        #expect(stub.addedExpenses.first?.revision == 1)
        #expect(vm.friendBalances.first?.netBalance == 25)
    }

    @Test
    func addExpenseRejectsMismatchedCustomSplits() async {
        let stub = SplitServiceStub()
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())

        let success = await vm.addExpense(
            userId: "me", description: "Trip", amount: 100, currency: "USD",
            paidBy: "me", participants: ["me", "b"],
            splits: ["me": 30, "b": 30] // sums to 60, not 100
        )

        #expect(!success)
        #expect(stub.addedExpenses.isEmpty)
        #expect(vm.errorMessage != nil)
    }

    @Test
    func addExpenseRequiresAtLeastTwoParticipants() async {
        let vm = SplitViewModel(service: SplitServiceStub(), writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        let success = await vm.addExpense(
            userId: "me", description: "Solo", amount: 10, currency: "USD",
            paidBy: "me", participants: ["me"]
        )
        #expect(!success)
    }

    @Test
    func updateExpenseOverwritesInPlaceAndRecomputesBalances() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "b", displayName: "Rohan", email: "r@x.com")]
        stub.expensesResult = [
            SplitExpense(
                id: "e1", description: "Groceries", amount: 50, currency: "USD",
                paidBy: "me", participants: ["me", "b"],
                splitAmounts: ["me": 25, "b": 25], createdBy: "me", revision: 7
            )
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")
        #expect(vm.friendBalances.first?.netBalance == 25)

        let success = await vm.updateExpense(
            userId: "me", expenseId: "e1", description: "Groceries (corrected)",
            amount: 80, currency: "USD", paidBy: "me", participants: ["me", "b"]
        )

        #expect(success)
        #expect(stub.updatedExpenses.count == 1)
        #expect(stub.updatedExpenses.first?.id == "e1")
        #expect(stub.updatedExpenses.first?.description == "Groceries (corrected)")
        #expect(stub.updatedExpenses.first?.splitAmounts["b"] == 40)
        #expect(stub.updatedExpenses.first?.revision == 8)
        // Still exactly one expense on the model — an overwrite, not an append.
        #expect(vm.expenses.count == 1)
        #expect(vm.friendBalances.first?.netBalance == 40)
    }

    @Test
    func updateExpenseFailsForUnknownId() async {
        let stub = SplitServiceStub()
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())

        let success = await vm.updateExpense(
            userId: "me", expenseId: "missing", description: "Ghost",
            amount: 10, currency: "USD", paidBy: "me", participants: ["me", "b"]
        )

        #expect(!success)
        #expect(stub.updatedExpenses.isEmpty)
        #expect(vm.errorMessage != nil)
    }

    @Test
    func recordSettlementClearsBalance() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "b", displayName: "Rohan", email: "r@x.com")]
        stub.expensesResult = [
            SplitExpense(
                id: "e1", description: "Rent", amount: 100, currency: "USD",
                paidBy: "b", participants: ["me", "b"],
                splitAmounts: ["me": 50, "b": 50], createdBy: "b"
            )
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")
        #expect(vm.totalYouOwe == 50)

        let success = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "b", amount: 50, currency: "USD"
        )

        #expect(success)
        #expect(stub.addedSettlements.count == 1)
        #expect(vm.totalYouOwe == 0)
        #expect(vm.friendBalances.isEmpty)
    }

    @Test
    func suggestedSettlementsOnlyIncludeCurrentUser() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [
            SplitFriend(friendUid: "b", displayName: "B", email: "b@x.com"),
            SplitFriend(friendUid: "c", displayName: "C", email: "c@x.com")
        ]
        stub.expensesResult = [
            SplitExpense(
                id: "e1", description: "Hotel", amount: 90, currency: "USD",
                paidBy: "b", participants: ["me", "b", "c"],
                splitAmounts: ["me": 30, "b": 30, "c": 30], createdBy: "b"
            )
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let suggestions = vm.suggestedSettlements(currentUid: "me")
        #expect(suggestions.count == 1)
        #expect(suggestions.first?.fromUid == "me")
        #expect(suggestions.first?.toUid == "b")
        #expect(suggestions.first?.amount == 30)
    }

    @Test
    func whenTheyOweYouTheSuggestionSaysTheyPayYou() async {
        // Regression: "Bali" bug — I paid $100 split with Shreyank, he owes
        // me $50, yet Settle Up said "Pay Shreyank". Positions fed to the
        // suggestion engine were sign-inverted.
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "shrey", displayName: "Shreyank", email: "s@x.com")]
        let group = SplitGroup(id: "bali", name: "Bali", memberUids: ["me", "shrey"],
                               memberNames: ["me": "You", "shrey": "Shreyank"], createdBy: "me")
        stub.groupsResult = [group]
        stub.expensesResult = [
            SplitExpense(id: "e1", description: "Dinner", amount: 100, currency: "USD",
                         paidBy: "me", participants: ["me", "shrey"],
                         splitAmounts: ["me": 50, "shrey": 50], groupId: "bali", createdBy: "me")
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        // Overall suggestion: Shreyank pays me.
        let overall = vm.suggestedSettlements(currentUid: "me")
        #expect(overall.first?.fromUid == "shrey")
        #expect(overall.first?.toUid == "me")
        #expect(overall.first?.amount == 50)

        // Group suggestion: same direction, same amount.
        let inGroup = vm.groupSuggestedSettlements(group, currentUid: "me")
        #expect(inGroup.first?.fromUid == "shrey")
        #expect(inGroup.first?.toUid == "me")
        #expect(inGroup.first?.amount == 50)
    }

    @Test
    func groupBalancesAreScopedToTheGroup() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [
            SplitFriend(friendUid: "b", displayName: "B", email: "b@x.com"),
            SplitFriend(friendUid: "c", displayName: "C", email: "c@x.com")
        ]
        let group = SplitGroup(
            id: "g1", name: "Apartment", memberUids: ["me", "b"],
            memberNames: ["me": "You", "b": "B"], createdBy: "me"
        )
        stub.groupsResult = [group]
        stub.expensesResult = [
            // In-group: b owes me 25.
            SplitExpense(
                id: "e1", description: "Rent", amount: 50, currency: "USD",
                paidBy: "me", participants: ["me", "b"],
                splitAmounts: ["me": 25, "b": 25], groupId: "g1", createdBy: "me"
            ),
            // Outside the group: must NOT affect group balances.
            SplitExpense(
                id: "e2", description: "Dinner", amount: 40, currency: "USD",
                paidBy: "c", participants: ["me", "c"],
                splitAmounts: ["me": 20, "c": 20], createdBy: "c"
            )
        ]

        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let groupBalances = vm.groupBalances(group, currentUid: "me")
        #expect(groupBalances.count == 1)
        #expect(groupBalances.first?.friendUid == "b")
        #expect(groupBalances.first?.netBalance == 25)
        #expect(vm.groupNetsByCurrency(group, currentUid: "me").first?.net == 25)
        // Overall balances still include both worlds.
        #expect(vm.friendBalances.count == 2)
    }

    @Test
    func createGroupIncludesCreatorAndNames() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "b", displayName: "Rohan", email: "r@x.com")]
        stub.memberProfilesResult = [
            SplitMemberProfile(uid: "me", displayName: "Daksh"),
            SplitMemberProfile(uid: "b", displayName: "Rohan")
        ]
        let vm = SplitViewModel(service: stub, makeId: { "g-1" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let success = await vm.createGroup(userId: "me", name: "Goa Trip", memberUids: ["b"])

        #expect(success)
        #expect(stub.createdGroups.count == 1)
        let group = stub.createdGroups[0]
        #expect(group.memberUids.contains("me"))
        #expect(group.memberUids.contains("b"))
        #expect(group.memberNames["me"] == "Daksh")
        #expect(group.memberNames["b"] == "Rohan")
        #expect(group.memberNames["me"] != "You")
        #expect(stub.requestedMemberProfiles.contains { Set($0) == Set(["me", "b"]) })
        #expect(vm.groups.first?.id == "g-1")
    }

    @Test
    func displayNameForCurrentUserIsViewOnlyAndLegacyYouIsMasked() async {
        let stub = SplitServiceStub()
        let group = SplitGroup(
            id: "g1",
            name: "Trip",
            memberUids: ["creator", "me"],
            memberNames: ["creator": "You", "me": "Daksh"],
            createdBy: "creator"
        )
        stub.groupsResult = [group]
        stub.expensesResult = [
            SplitExpense(
                id: "e1",
                description: "Dinner",
                amount: 40,
                currency: "USD",
                paidBy: "creator",
                participants: ["creator", "me"],
                splitAmounts: ["creator": 20, "me": 20],
                groupId: "g1",
                createdBy: "creator"
            )
        ]

        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        #expect(vm.displayName(for: "me", currentUserId: "me") == "You")
        #expect(vm.displayName(for: "creator", currentUserId: "me") == "Friend")
        #expect(vm.groupBalances(group, currentUid: "me").first?.displayName != "You")
    }

    @Test
    func createGroupRequiresNameAndMembers() async {
        let vm = SplitViewModel(service: SplitServiceStub(), writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        #expect(!(await vm.createGroup(userId: "me", name: "  ", memberUids: ["b"])))
        #expect(!(await vm.createGroup(userId: "me", name: "Trip", memberUids: [])))
    }

    @Test
    func groupSettlementOnlyAffectsGroupBalance() async {
        let stub = SplitServiceStub()
        let group = SplitGroup(
            id: "g1", name: "Apt", memberUids: ["me", "b"],
            memberNames: ["b": "B"], createdBy: "me"
        )
        stub.groupsResult = [group]
        stub.expensesResult = [
            SplitExpense(
                id: "e1", description: "Rent", amount: 50, currency: "USD",
                paidBy: "b", participants: ["me", "b"],
                splitAmounts: ["me": 25, "b": 25], groupId: "g1", createdBy: "b"
            )
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")
        #expect(vm.groupNetsByCurrency(group, currentUid: "me").first?.net == -25)

        let success = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "b",
            amount: 25, currency: "USD", groupId: "g1"
        )

        #expect(success)
        #expect(stub.addedSettlements.first?.groupId == "g1")
        #expect(vm.groupNetsByCurrency(group, currentUid: "me").isEmpty)
    }

    @Test
    func searchExcludesExistingFriendsAndSendsRequestByUid() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "b", displayName: "B", email: "b@x.com")]
        stub.searchResults = [
            SplitFriend(friendUid: "b", displayName: "B", email: "b@x.com"),      // already a friend
            SplitFriend(friendUid: "new", displayName: "Neha", email: "n@x.com")
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        await vm.searchUsers(userId: "me", query: "ne")
        #expect(vm.searchResults.count == 1)
        #expect(vm.searchResults.first?.friendUid == "new")

        let success = await vm.sendFriendRequest(userId: "me", friend: vm.searchResults[0])
        #expect(success)
        // Request sent — pending, NOT an accepted friend yet.
        #expect(vm.outgoingRequests.contains { $0.friendUid == "new" })
        #expect(!vm.acceptedFriends.contains { $0.friendUid == "new" })
        #expect(vm.searchResults.isEmpty)
    }

    @Test
    func acceptingIncomingRequestMakesFriends() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [
            SplitFriend(friendUid: "req", displayName: "Asha", email: "a@x.com", status: .incoming)
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        #expect(vm.incomingRequests.count == 1)
        #expect(vm.acceptedFriends.isEmpty)

        let ok = await vm.acceptFriendRequest(userId: "me", friendUid: "req")
        #expect(ok)
        #expect(stub.respondedRequests.first?.accept == true)
        #expect(vm.acceptedFriends.contains { $0.friendUid == "req" })
        #expect(vm.incomingRequests.isEmpty)
    }

    @Test
    func decliningRequestRemovesEdge() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [
            SplitFriend(friendUid: "req", displayName: "Asha", email: "a@x.com", status: .incoming)
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let ok = await vm.declineFriendRequest(userId: "me", friendUid: "req")
        #expect(ok)
        #expect(stub.respondedRequests.first?.accept == false)
        #expect(vm.friends.isEmpty)
    }

    @Test
    func groupCreationRejectsPendingFriends() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [
            SplitFriend(friendUid: "ok", displayName: "OK", email: "o@x.com", status: .accepted),
            SplitFriend(friendUid: "pending", displayName: "P", email: "p@x.com", status: .outgoing)
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let blocked = await vm.createGroup(userId: "me", name: "Trip", memberUids: ["ok", "pending"])
        #expect(!blocked)
        #expect(vm.errorMessage != nil)

        let allowed = await vm.createGroup(userId: "me", name: "Trip", memberUids: ["ok"])
        #expect(allowed)
        #expect(stub.createdGroups.count == 1)
    }

    @Test
    func groupActivityInterleavesExpensesAndPaymentsNewestFirst() async {
        let stub = SplitServiceStub()
        let group = SplitGroup(id: "g1", name: "Apt", memberUids: ["me", "b"],
                               memberNames: [:], createdBy: "me")
        stub.groupsResult = [group]
        let now = Date()
        stub.expensesResult = [
            SplitExpense(id: "e-old", description: "Groceries", amount: 60, currency: "USD",
                         paidBy: "me", participants: ["me", "b"], splitAmounts: ["me": 30, "b": 30],
                         groupId: "g1", createdBy: "me", createdAt: now.addingTimeInterval(-3 * 86_400)),
            SplitExpense(id: "e-mid", description: "Wifi", amount: 40, currency: "USD",
                         paidBy: "b", participants: ["me", "b"], splitAmounts: ["me": 20, "b": 20],
                         groupId: "g1", createdBy: "b", createdAt: now.addingTimeInterval(-2 * 86_400))
        ]
        stub.settlementsResult = [
            SplitSettlement(id: "p-new", fromUid: "b", toUid: "me", amount: 10, currency: "USD",
                            groupId: "g1", createdBy: "b", createdAt: now.addingTimeInterval(-86_400))
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let feed = vm.groupActivity(group)
        #expect(feed.map(\.id) == ["payment-p-new", "expense-e-mid", "expense-e-old"])
    }

    @Test
    func groupAndPersonalDebtsSumIntoOneFriendBalance() async {
        // The user's exact spec: A owes B $20 in a group and $5 personally
        // → the friend level must read $25, with a visible breakdown, and
        // a full settle must clear BOTH ledgers.
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "a", displayName: "A", email: "a@x.com")]
        let group = SplitGroup(id: "g1", name: "Apt", memberUids: ["me", "a"],
                               memberNames: [:], createdBy: "me")
        stub.groupsResult = [group]
        stub.expensesResult = [
            // Group: I paid 40 split 2 ways → A owes me 20 in g1.
            SplitExpense(id: "e1", description: "Groceries", amount: 40, currency: "USD",
                         paidBy: "me", participants: ["me", "a"],
                         splitAmounts: ["me": 20, "a": 20], groupId: "g1", createdBy: "me"),
            // Personal: I paid 10 split 2 ways → A owes me 5 outside groups.
            SplitExpense(id: "e2", description: "Coffee", amount: 10, currency: "USD",
                         paidBy: "me", participants: ["me", "a"],
                         splitAmounts: ["me": 5, "a": 5], createdBy: "me")
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        // Friend level: ONE number, the sum.
        #expect(vm.friendBalances.first?.netBalance == 25)

        // Breakdown: $20 from the group, $5 personal — sums to the total.
        let slices = vm.balanceBreakdown(with: "a", currentUid: "me")
        #expect(slices.count == 2)
        #expect(slices.first?.groupId == "g1" && slices.first?.net == 20)
        #expect(slices.last?.groupId == nil && slices.last?.net == 5)
        #expect(slices.reduce(Decimal(0)) { $0 + $1.net } == vm.friendBalances.first?.netBalance)

        // Group view shows only its own slice.
        #expect(vm.groupNetsByCurrency(group, currentUid: "me").first?.net == 20)

        // Full settle ($25) clears the group ledger AND the personal one.
        let ok = await vm.settleWithFriend(userId: "me", friendUid: "a", amount: 25, currency: "USD")
        #expect(ok)
        #expect(stub.addedSettlements.count == 2)
        #expect(stub.addedSettlements.contains { $0.groupId == "g1" && $0.amount == 20 })
        #expect(stub.addedSettlements.contains { $0.groupId == nil && $0.amount == 5 })
        #expect(vm.friendBalances.isEmpty)
        #expect(vm.groupNetsByCurrency(group, currentUid: "me").isEmpty)
        #expect(vm.balanceBreakdown(with: "a", currentUid: "me").isEmpty)
    }

    // MARK: Multicurrency

    @Test
    func groupForeignCurrencyExpenseFreezesRateAndConvertsBalance() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "b", displayName: "B", email: "b@x.com")]
        let group = SplitGroup(id: "g", name: "Goa", memberUids: ["me", "b"],
                               memberNames: [:], createdBy: "me", currency: "INR")
        stub.groupsResult = [group]
        let vm = SplitViewModel(service: stub, makeId: { "x" }, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        // I paid $100 in an INR-settling group at rate 80 → ₹8,000; b owes ₹4,000.
        let ok = await vm.addExpense(
            userId: "me", description: "Dinner", amount: 100, currency: "USD",
            paidBy: "me", participants: ["me", "b"], groupId: "g", exchangeRate: 80)
        #expect(ok)
        // Original is preserved forever…
        #expect(stub.addedExpenses.first?.amount == 100)
        #expect(stub.addedExpenses.first?.currency == "USD")
        // …and the FX snapshot is frozen onto the expense.
        #expect(stub.addedExpenses.first?.settlementCurrency == "INR")
        #expect(stub.addedExpenses.first?.fxRateToSettlement == 80)
        // The balance reads in the group's settlement currency.
        #expect(vm.friendBalances.first?.currency == "INR")
        #expect(vm.friendBalances.first?.netBalance == 4000)
        let nets = vm.groupNetsByCurrency(group, currentUid: "me")
        #expect(nets.first?.net == 4000)
        #expect(nets.first?.currency == "INR")
    }

    @Test
    func friendOwingInTwoCurrenciesListsSeparatelyAndSettlesIndependently() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "b", displayName: "B", email: "b@x.com")]
        stub.expensesResult = [
            SplitExpense(id: "u", description: "Coffee", amount: 10, currency: "USD",
                         paidBy: "me", participants: ["me", "b"], splitAmounts: ["me": 5, "b": 5],
                         createdBy: "me", settlementCurrency: "USD", fxRateToSettlement: 1),
            SplitExpense(id: "i", description: "Auto", amount: 200, currency: "INR",
                         paidBy: "me", participants: ["me", "b"], splitAmounts: ["me": 100, "b": 100],
                         createdBy: "me", settlementCurrency: "INR", fxRateToSettlement: 1)
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let balances = vm.currencyBalances(with: "b")
        #expect(balances.count == 2)
        #expect(Set(balances.map(\.currency)) == ["USD", "INR"])

        // Settling the USD balance must not touch the INR one.
        let ok = await vm.settleWithFriend(userId: "me", friendUid: "b", amount: 5, currency: "USD")
        #expect(ok)
        let after = vm.currencyBalances(with: "b")
        #expect(after.count == 1)
        #expect(after.first?.currency == "INR")
        #expect(after.first?.netBalance == 100)
    }

    // MARK: Settle-up semantics

    @Test
    func suggestionsArePairwiseNeverReroutedThroughThirdParties() async {
        // Splitwise default (no debt simplification): I owe A 20, B owes me
        // 20. Two pairwise payments — NEVER "B pays A" rerouting, which
        // would disagree with the displayed balances and corrupt ledgers.
        let stub = SplitServiceStub()
        stub.friendsResult = [
            SplitFriend(friendUid: "a", displayName: "A", email: "a@x.com"),
            SplitFriend(friendUid: "b", displayName: "B", email: "b@x.com")
        ]
        stub.expensesResult = [
            SplitExpense(id: "e1", description: "A paid", amount: 40, currency: "USD",
                         paidBy: "a", participants: ["me", "a"],
                         splitAmounts: ["me": 20, "a": 20], createdBy: "a"),
            SplitExpense(id: "e2", description: "I paid", amount: 40, currency: "USD",
                         paidBy: "me", participants: ["me", "b"],
                         splitAmounts: ["me": 20, "b": 20], createdBy: "me")
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let suggestions = vm.suggestedSettlements(currentUid: "me")
        #expect(suggestions.count == 2)
        #expect(suggestions.contains { $0.fromUid == "me" && $0.toUid == "a" && $0.amount == 20 })
        #expect(suggestions.contains { $0.fromUid == "b" && $0.toUid == "me" && $0.amount == 20 })
        // Every suggestion matches a displayed balance row exactly.
        for transfer in suggestions {
            let counterpart = transfer.fromUid == "me" ? transfer.toUid : transfer.fromUid
            let balance = vm.friendBalances.first { $0.friendUid == counterpart }
            #expect(abs(balance?.netBalance ?? 0) == transfer.amount)
        }
    }

    @Test
    func groupRefreshMergesOtherMembersPaymentsWithoutDuplicates() async {
        let stub = SplitServiceStub()
        let group = SplitGroup(id: "g1", name: "Trip", memberUids: ["me", "b", "c"],
                               memberNames: [:], createdBy: "me")
        stub.groupsResult = [group]
        // My per-user load already sees a payment I'm part of…
        let mine = SplitSettlement(id: "s1", fromUid: "b", toUid: "me", amount: 10,
                                   currency: "USD", groupId: "g1", createdBy: "b")
        stub.settlementsResult = [mine]
        // …the group feed also contains it (dupe) plus one between b and c
        // that the per-user query can never return.
        let theirs = SplitSettlement(id: "s2", fromUid: "b", toUid: "c", amount: 7,
                                     currency: "USD", groupId: "g1", createdBy: "b")
        stub.groupSettlementsResult = [mine, theirs]

        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")
        // `load` now pulls the group feed as well as the per-user one, so
        // the b→c payment — which the per-user query can never return — is
        // already visible. Asserting IDs rather than a count: this test is
        // about not DUPLICATING s1 across the two sources, and a bare count
        // cannot tell ["s1", "s2"] from ["s1", "s1"].
        #expect(vm.groupSettlements(group).map(\.id).sorted() == ["s1", "s2"])

        await vm.refreshGroupSettlements(userId: "me", group: group)
        let visible = vm.groupSettlements(group)
        #expect(visible.map(\.id).sorted() == ["s1", "s2"])   // merged, not duplicated
        #expect(visible.contains { $0.id == "s2" })       // b → c now visible to me
    }

    @Test
    func friendLevelSettleZeroesGroupLedgerToo() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "fr", displayName: "Asha", email: "a@x.com")]
        let group = SplitGroup(id: "g1", name: "Trip", memberUids: ["me", "fr"],
                               memberNames: ["me": "You", "fr": "Asha"], createdBy: "me")
        stub.groupsResult = [group]
        stub.expensesResult = [
            SplitExpense(id: "e1", description: "Dinner", amount: 40, currency: "USD",
                         paidBy: "me", participants: ["me", "fr"],
                         splitAmounts: ["me": 20, "fr": 20], groupId: "g1", createdBy: "me")
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        // Settle from the FRIEND level (no group context).
        let ok = await vm.settleWithFriend(userId: "me", friendUid: "fr", amount: 20, currency: "USD")
        #expect(ok)
        // The payment must be recorded against the group's ledger…
        #expect(stub.addedSettlements.count == 1)
        #expect(stub.addedSettlements.first?.groupId == "g1")
        // …so BOTH views agree: nothing left to settle anywhere.
        #expect(vm.suggestedSettlements(currentUid: "me").isEmpty)
        #expect(vm.groupSuggestedSettlements(group, currentUid: "me").isEmpty)
        #expect(vm.groupNetsByCurrency(group, currentUid: "me").isEmpty)

        // And a second settle is refused outright.
        let again = await vm.settleWithFriend(userId: "me", friendUid: "fr", amount: 20, currency: "USD")
        #expect(!again)
        #expect(stub.addedSettlements.count == 1)
    }

    @Test
    func settleAmountIsCappedAtWhatIsOwed() async {
        let stub = SplitServiceStub()
        stub.expensesResult = [
            SplitExpense(id: "e1", description: "Dinner", amount: 40, currency: "USD",
                         paidBy: "me", participants: ["me", "fr"],
                         splitAmounts: ["me": 20, "fr": 20], createdBy: "me")
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        // They owe 20; trying to record 999 must cap at 20, never flip direction.
        let ok = await vm.settleWithFriend(userId: "me", friendUid: "fr", amount: 999, currency: "USD")
        #expect(ok)
        #expect(stub.addedSettlements.reduce(Decimal(0)) { $0 + $1.amount } == 20)
        #expect(vm.suggestedSettlements(currentUid: "me").isEmpty)
    }

    @Test
    func settleAllocatesAcrossMixedScopes() async {
        let stub = SplitServiceStub()
        // The group has to EXIST for a group-scoped settlement to be written:
        // `scopeWritable` refuses a scope whose group it cannot see, because
        // the server validates every group settlement against the group doc
        // and its roster. Without this the payment correctly falls back to a
        // friend-level settlement with no groupId.
        stub.groupsResult = [
            SplitGroup(id: "g1", name: "Trip", memberUids: ["me", "fr"],
                       memberNames: ["me": "You", "fr": "Friend"], createdBy: "me")
        ]
        stub.expensesResult = [
            // Group g1: they owe me 30.
            SplitExpense(id: "e1", description: "Hotel", amount: 60, currency: "USD",
                         paidBy: "me", participants: ["me", "fr"],
                         splitAmounts: ["me": 30, "fr": 30], groupId: "g1", createdBy: "me"),
            // Non-group: I owe them 10.
            SplitExpense(id: "e2", description: "Coffee", amount: 20, currency: "USD",
                         paidBy: "fr", participants: ["me", "fr"],
                         splitAmounts: ["me": 10, "fr": 10], createdBy: "fr")
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        // Overall they owe 20 → one payment of 20, applied to the g1 ledger.
        let ok = await vm.settleWithFriend(userId: "me", friendUid: "fr", amount: 20, currency: "USD")
        #expect(ok)
        #expect(stub.addedSettlements.count == 1)
        #expect(stub.addedSettlements.first?.groupId == "g1")
        #expect(stub.addedSettlements.first?.fromUid == "fr")
        #expect(vm.suggestedSettlements(currentUid: "me").isEmpty)
    }

    @Test
    func partialSettleLeavesRemainderThenFullSettleCloses() async {
        let stub = SplitServiceStub()
        stub.expensesResult = [
            SplitExpense(id: "e1", description: "Rent", amount: 40, currency: "USD",
                         paidBy: "me", participants: ["me", "fr"],
                         splitAmounts: ["me": 20, "fr": 20], groupId: "g1", createdBy: "me")
        ]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        _ = await vm.settleWithFriend(userId: "me", friendUid: "fr", amount: 8, currency: "USD")
        #expect(vm.friendBalances.first?.netBalance == 12)

        _ = await vm.settleWithFriend(userId: "me", friendUid: "fr", amount: 99, currency: "USD")
        #expect(vm.friendBalances.isEmpty)
        let third = await vm.settleWithFriend(userId: "me", friendUid: "fr", amount: 5, currency: "USD")
        #expect(!third)
    }

    @Test
    func createGroupStoresChosenCurrency() async {
        let stub = SplitServiceStub()
        stub.friendsResult = [SplitFriend(friendUid: "ok", displayName: "OK", email: "o@x.com")]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")

        let success = await vm.createGroup(userId: "me", name: "Goa Trip", memberUids: ["ok"], currency: "INR")
        #expect(success)
        #expect(stub.createdGroups.first?.currency == "INR")

        // Currency omitted -> nil (renders in the viewer's currency).
        _ = await vm.createGroup(userId: "me", name: "Apt", memberUids: ["ok"])
        #expect(stub.createdGroups.last?.currency == nil)
    }

    @Test
    func legacyGroupsWithoutCurrencyDecodeAsNil() throws {
        let json = #"{"id":"g1","name":"Old","memberUids":["a"],"memberNames":{"a":"A"},"createdBy":"a","createdAt":700000000}"#
        let group = try JSONDecoder().decode(SplitGroup.self, from: Data(json.utf8))
        #expect(group.currency == nil)
    }

    @Test
    func legacyFriendsWithoutStatusDecodeAsAccepted() throws {
        let json = #"{"friendUid":"old","displayName":"Old Pal","email":"old@x.com"}"#
        let friend = try JSONDecoder().decode(SplitFriend.self, from: Data(json.utf8))
        #expect(friend.status == .accepted)
    }

    @Test
    func shortQueriesDoNotSearch() async {
        let stub = SplitServiceStub()
        stub.searchResults = [SplitFriend(friendUid: "x", displayName: "X", email: "x@x.com")]
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.searchUsers(userId: "me", query: "a")
        #expect(vm.searchResults.isEmpty)
    }

    @Test
    func loadFailureSurfacesError() async {
        let stub = SplitServiceStub()
        stub.thrownError = NSError(domain: "test", code: 1)
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")
        #expect(vm.errorMessage != nil)
    }
}
