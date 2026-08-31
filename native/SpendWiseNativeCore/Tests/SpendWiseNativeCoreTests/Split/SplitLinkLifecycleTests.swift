import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Stub service (lifecycle tests)

private final class LifecycleServiceStub: SplitService, @unchecked Sendable {
    var expensesResult: [SplitExpense] = []
    var thrownError: Error?
    private(set) var deletedExpenseIds: [String] = []
    private(set) var updatedExpenses: [SplitExpense] = []

    func friends(userId: String) async throws -> [SplitFriend] { [] }
    func sendFriendRequest(userId: String, email: String) async throws -> SplitFriend {
        SplitFriend(friendUid: "x", displayName: "X", email: email, status: .outgoing)
    }
    func sendFriendRequest(userId: String, friendUid: String) async throws -> SplitFriend {
        SplitFriend(friendUid: friendUid, displayName: "X", email: "", status: .outgoing)
    }
    func removeFriend(userId: String, friendUid: String) async throws {}
    func respondToFriendRequest(userId: String, friendUid: String, accept: Bool) async throws {}
    func searchUsers(matching query: String, excluding userId: String) async throws -> [SplitFriend] { [] }
    func splitExpenses(userId: String) async throws -> [SplitExpense] { expensesResult }
    func addSplitExpense(_ expense: SplitExpense) async throws {}
    func deleteSplitExpense(id: String) async throws {
        if let thrownError { throw thrownError }
        deletedExpenseIds.append(id)
    }
    func updateSplitExpense(_ expense: SplitExpense) async throws {
        if let thrownError { throw thrownError }
        updatedExpenses.append(expense)
    }
    func addSettlement(_ settlement: SplitSettlement) async throws {}
    func settlements(userId: String) async throws -> [SplitSettlement] { [] }
    func groupSettlements(groupId: String) async throws -> [SplitSettlement] { [] }
    func groups(userId: String) async throws -> [SplitGroup] { [] }
    func createGroup(_ group: SplitGroup) async throws {}
    func updateGroup(_ group: SplitGroup) async throws {}
    func deleteGroup(id: String) async throws {}
    func memberProfiles(uids: [String]) async throws -> [SplitMemberProfile] { [] }
}

// MARK: - Tests

/// Bridge lifecycle: editing or deleting a split record must notify the
/// host so a linked personal expense never keeps a stale share.
@MainActor
struct SplitLinkLifecycleTests {
    private func makeVM(_ stub: LifecycleServiceStub) async -> SplitViewModel {
        let vm = SplitViewModel(service: stub, writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString), snapshotStore: SnapshotStore.temporary())
        await vm.load(userId: "me")
        return vm
    }

    private func expense(id: String = "se1") -> SplitExpense {
        SplitExpense(
            id: id, description: "Dinner", amount: 2000, currency: "INR",
            paidBy: "me", participants: ["me", "b"],
            splitAmounts: ["me": 1000, "b": 1000], createdBy: "me"
        )
    }

    @Test
    func deleteFiresUnlink() async {
        let stub = LifecycleServiceStub()
        stub.expensesResult = [expense()]
        let vm = await makeVM(stub)

        var received: (id: String, userId: String, share: Decimal?)?
        var fired = false
        vm.onSplitRecordChanged = { id, uid, share in
            received = (id, uid, share)
            fired = true
        }

        let success = await vm.deleteExpense(userId: "me", expenseId: "se1")
        #expect(success)
        #expect(fired)
        #expect(received?.id == "se1")
        #expect(received?.userId == "me")
        #expect(received?.share == nil)
    }

    @Test
    func deleteFailureDoesNotFireHook() async {
        let stub = LifecycleServiceStub()
        stub.expensesResult = [expense()]
        stub.thrownError = NSError(domain: "x", code: 1)
        let vm = await makeVM(stub)

        var fired = false
        vm.onSplitRecordChanged = { _, _, _ in fired = true }

        let success = await vm.deleteExpense(userId: "me", expenseId: "se1")
        #expect(!success)
        #expect(!fired)
    }

    @Test
    func editFiresNewShare() async {
        let stub = LifecycleServiceStub()
        stub.expensesResult = [expense()]
        let vm = await makeVM(stub)

        var received: (id: String, share: Decimal?)?
        vm.onSplitRecordChanged = { id, _, share in
            received = (id, share)
        }

        // Re-split unevenly: my share drops from 1000 to 500.
        let success = await vm.updateExpense(
            userId: "me", expenseId: "se1",
            description: "Dinner", amount: 2000, currency: "INR",
            paidBy: "me", participants: ["me", "b"],
            splits: ["me": 500, "b": 1500]
        )
        #expect(success)
        #expect(received?.id == "se1")
        #expect(received?.share == 500)
    }

    @Test
    func editRemovingUserFiresUnlink() async {
        let stub = LifecycleServiceStub()
        stub.expensesResult = [expense()]
        let vm = await makeVM(stub)

        var received: Decimal?? = Decimal(-1)
        vm.onSplitRecordChanged = { _, _, share in
            received = share
        }

        // The user is no longer part of the split at all → unlink.
        let success = await vm.updateExpense(
            userId: "me", expenseId: "se1",
            description: "Dinner", amount: 2000, currency: "INR",
            paidBy: "b", participants: ["b", "c"],
            splits: ["b": 1000, "c": 1000]
        )
        #expect(success)
        #expect(received == Decimal??.some(nil))
    }

    @Test
    func editWithFullCoverageFiresZeroShare() async {
        let stub = LifecycleServiceStub()
        stub.expensesResult = [expense()]
        let vm = await makeVM(stub)

        var received: Decimal??
        vm.onSplitRecordChanged = { _, _, share in
            received = share
        }

        // Still a participant, but friends covered me: share 0, NOT unlink.
        let success = await vm.updateExpense(
            userId: "me", expenseId: "se1",
            description: "Dinner", amount: 2000, currency: "INR",
            paidBy: "me", participants: ["me", "b"],
            splits: ["me": 0, "b": 2000]
        )
        #expect(success)
        #expect(received == Decimal??.some(0))
    }
}
