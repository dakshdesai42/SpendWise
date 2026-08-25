import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Offline trip mode
//
// THE PROMISE: a bill logged with no signal is real. It stays in the
// ledger with a badge, survives refreshes, relaunches, and snapshot
// merges, and lands on the server by itself when the connection returns.

private final class OfflineSplitServiceStub: SplitService, @unchecked Sendable {
    var isOffline = false
    private(set) var writtenExpenses: [SplitExpense] = []
    private(set) var writtenSettlements: [SplitSettlement] = []
    var pushSnapshot: ((SplitGroupRealtimeSnapshot) -> Void)?

    private struct Sub: SplitRealtimeSubscription { func cancel() {} }
    private var offlineError: Error {
        URLError(.notConnectedToInternet)
    }

    func friends(userId: String) async throws -> [SplitFriend] { [] }
    func sendFriendRequest(userId: String, email: String) async throws -> SplitFriend {
        SplitFriend(friendUid: "x", displayName: "X", email: email, status: .outgoing)
    }
    func sendFriendRequest(userId: String, friendUid: String) async throws -> SplitFriend {
        SplitFriend(friendUid: friendUid, displayName: "X", email: "", status: .outgoing)
    }
    func respondToFriendRequest(userId: String, friendUid: String, accept: Bool) async throws {}
    func removeFriend(userId: String, friendUid: String) async throws {}
    func searchUsers(matching query: String, excluding userId: String) async throws -> [SplitFriend] { [] }
    func splitExpenses(userId: String) async throws -> [SplitExpense] { [] }
    func addSplitExpense(_ expense: SplitExpense) async throws {
        if isOffline { throw offlineError }
        writtenExpenses.append(expense)
    }
    func deleteSplitExpense(id: String) async throws {}
    func settlements(userId: String) async throws -> [SplitSettlement] { [] }
    func addSettlement(_ settlement: SplitSettlement) async throws {
        if isOffline { throw offlineError }
        writtenSettlements.append(settlement)
    }
    func deleteSettlement(id: String) async throws {}
    func groups(userId: String) async throws -> [SplitGroup] { [] }
    func createGroup(_ group: SplitGroup) async throws {}
    func deleteGroup(id: String) async throws {}

    func observeGroupActivity(
        userId: String,
        groupId: String,
        onUpdate: @escaping (SplitGroupRealtimeSnapshot) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription? {
        pushSnapshot = onUpdate
        return Sub()
    }
}

@MainActor
private func makeGroup() -> SplitGroup {
    SplitGroup(
        id: "g1",
        name: "Thailand",
        memberUids: ["me", "friend"],
        memberNames: ["me": "Me", "friend": "F"],
        createdBy: "me",
        currency: "THB"
    )
}

@MainActor
private func drainMainQueue() async {
    for _ in 0..<8 { await Task.yield() }
}

@MainActor
private func addOfflineExpense(_ vm: SplitViewModel) async -> Bool {
    await vm.addExpense(
        userId: "me",
        description: "Beach dinner",
        amount: 200,
        currency: "THB",
        paidBy: "me",
        participants: ["me", "friend"],
        groupId: "g1"
    )
}

@Suite("Offline trip mode")
@MainActor
struct OfflineSplitWriteTests {

    @Test("A bill logged offline stays in the ledger, badged, and queued")
    func offlineBillIsReal() async {
        let stub = OfflineSplitServiceStub()
        stub.isOffline = true
        let queue = SplitWriteQueue(testStorageKey: UUID().uuidString)
        let vm = SplitViewModel(service: stub, makeId: { "e1" }, writeQueue: queue, snapshotStore: SnapshotStore.temporary())

        let ok = await addOfflineExpense(vm)
        #expect(ok)                                           // logged, not lost
        #expect(vm.expenses.contains { $0.id == "e1" })       // in the ledger
        #expect(vm.isPendingSync("e1"))                       // wearing the badge
        #expect(vm.errorMessage == nil)                       // no apology needed
        #expect(await queue.pendingCount(userId: "me") == 1)  // parked on disk
        #expect(stub.writtenExpenses.isEmpty)                 // nothing reached the server
    }

    @Test("A snapshot without the queued doc must not erase it")
    func queuedDocSurvivesSnapshots() async {
        let stub = OfflineSplitServiceStub()
        stub.isOffline = true
        let queue = SplitWriteQueue(testStorageKey: UUID().uuidString)
        let vm = SplitViewModel(service: stub, makeId: { "e1" }, writeQueue: queue, snapshotStore: SnapshotStore.temporary())
        let group = makeGroup()
        vm.startObservingGroup(userId: "me", group: group)
        stub.pushSnapshot?(.init(group: group, expenses: [], settlements: []))
        await drainMainQueue()

        _ = await addOfflineExpense(vm)
        // The server knows nothing about e1 — its snapshot omits it.
        stub.pushSnapshot?(.init(group: group, expenses: [], settlements: []))
        await drainMainQueue()
        #expect(vm.expenses.contains { $0.id == "e1" })
    }

    @Test("Reconnecting flushes the queue and clears the badge")
    func reconnectFlushLands() async {
        let stub = OfflineSplitServiceStub()
        stub.isOffline = true
        let queue = SplitWriteQueue(testStorageKey: UUID().uuidString)
        let vm = SplitViewModel(service: stub, makeId: { "e1" }, writeQueue: queue, snapshotStore: SnapshotStore.temporary())

        _ = await addOfflineExpense(vm)
        // Signal returns.
        stub.isOffline = false
        await vm.flushPendingWrites(userId: "me", force: true)

        #expect(stub.writtenExpenses.map(\.id) == ["e1"])     // landed
        #expect(!vm.isPendingSync("e1"))                      // badge gone
        #expect(vm.expenses.contains { $0.id == "e1" })       // still in the ledger
        #expect(await queue.pendingCount(userId: "me") == 0)  // queue empty
    }

    @Test("A payment recorded offline stays recorded, then syncs")
    func offlineSettlementIsReal() async {
        let stub = OfflineSplitServiceStub()
        stub.isOffline = true
        let queue = SplitWriteQueue(testStorageKey: UUID().uuidString)
        let vm = SplitViewModel(service: stub, makeId: { "s1" }, writeQueue: queue, snapshotStore: SnapshotStore.temporary())

        let ok = await vm.recordSettlement(
            userId: "me", fromUid: "me", toUid: "friend",
            amount: 100, currency: "THB", groupId: nil
        )
        #expect(ok)
        #expect(vm.settlements.contains { $0.id == "s1" })    // no rollback
        #expect(vm.isPendingSync("s1"))

        stub.isOffline = false
        await vm.flushPendingWrites(userId: "me", force: true)
        #expect(stub.writtenSettlements.map(\.id) == ["s1"])
        #expect(!vm.isPendingSync("s1"))
    }

    @Test("The queue survives a relaunch: a fresh VM rehydrates it on load")
    func queueSurvivesRelaunch() async {
        let stub = OfflineSplitServiceStub()
        stub.isOffline = true
        let key = UUID().uuidString
        let firstRun = SplitViewModel(
            service: stub, makeId: { "e1" },
            writeQueue: SplitWriteQueue(testStorageKey: key)
        , snapshotStore: SnapshotStore.temporary())
        _ = await addOfflineExpense(firstRun)

        // "Relaunch": a brand-new VM over the same on-disk queue. The temp
        // file persists because only init(testStorageKey:) wipes it — we
        // reuse the SAME queue actor to model the same store.
        let secondRun = SplitViewModel(
            service: stub, makeId: { "other" },
            writeQueue: firstRun.writeQueue
        , snapshotStore: SnapshotStore.temporary())
        await secondRun.load(userId: "me")
        #expect(secondRun.expenses.contains { $0.id == "e1" })
        #expect(secondRun.isPendingSync("e1"))
    }
}
