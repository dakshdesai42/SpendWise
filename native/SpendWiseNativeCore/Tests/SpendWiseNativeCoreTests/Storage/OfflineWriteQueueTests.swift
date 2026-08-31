import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Fixtures

private struct TestEntry: OfflineQueueEntry {
    let id: String
    let createdAt: Date
    let ownerId: String
    let payload: String?

    var isQueueable: Bool { payload != nil }

    init(id: String, ownerId: String = "me", secondsFromNow: TimeInterval = 0, payload: String? = "x") {
        self.id = id
        self.ownerId = ownerId
        self.createdAt = Date(timeIntervalSince1970: 1_700_000_000 + secondsFromNow)
        self.payload = payload
    }
}

private func tempDirectory(_ name: String = UUID().uuidString) -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("OfflineWriteQueueTests-\(name)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func writeRaw(_ string: String, to url: URL) {
    try? string.data(using: .utf8)!.write(to: url)
}

private func encoded(_ entries: [TestEntry]) -> Data {
    try! JSONEncoder().encode(entries)
}

// MARK: - Tests

@Suite("Offline write queue")
struct OfflineWriteQueueTests {

    // MARK: Basics

    @Test("Entries come back oldest first, whatever order they went in")
    func pendingIsOrderedByCreatedAt() async {
        let queue = OfflineWriteQueue<TestEntry>(testStorageKey: UUID().uuidString, label: "test")
        await queue.enqueue(TestEntry(id: "later", secondsFromNow: 60))
        await queue.enqueue(TestEntry(id: "earlier", secondsFromNow: 0))

        #expect(await queue.pending(ownerId: "me").map(\.id) == ["earlier", "later"])
    }

    @Test("An entry that could never be replayed is refused, not parked")
    func rejectsUnqueueableEntries() async {
        let queue = OfflineWriteQueue<TestEntry>(testStorageKey: UUID().uuidString, label: "test")

        #expect(await queue.enqueue(TestEntry(id: "empty-payload", payload: nil)) == .rejected)
        #expect(await queue.enqueue(TestEntry(id: "no-owner", ownerId: "")) == .rejected)
        #expect(await queue.pendingCount(ownerId: "me") == 0)
    }

    @Test("The same id can only be queued once, so a retry cannot duplicate a write")
    func deduplicatesById() async {
        let queue = OfflineWriteQueue<TestEntry>(testStorageKey: UUID().uuidString, label: "test")

        #expect(await queue.enqueue(TestEntry(id: "doc1")) == .persisted)
        #expect(await queue.enqueue(TestEntry(id: "doc1")) == .alreadyDurable)
        #expect(await queue.pendingCount(ownerId: "me") == 1)
    }

    @Test("A newly accepted entry reports that it reached disk")
    func acceptedEntryReportsPersisted() async {
        let directory = tempDirectory()
        let file = directory.appendingPathComponent("queue.json")
        let queue = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")

        #expect(await queue.enqueue(TestEntry(id: "durable")) == .persisted)

        let reloaded = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")
        #expect(await reloaded.pending(ownerId: "me").map(\.id) == ["durable"])
    }

    @Test("One account never sees or clears another's parked writes")
    func isolatesOwners() async {
        let queue = OfflineWriteQueue<TestEntry>(testStorageKey: UUID().uuidString, label: "test")
        await queue.enqueue(TestEntry(id: "mine", ownerId: "me"))
        await queue.enqueue(TestEntry(id: "theirs", ownerId: "someone-else"))

        #expect(await queue.pending(ownerId: "me").map(\.id) == ["mine"])
        #expect(await queue.pendingIds(ownerId: "someone-else") == ["theirs"])

        await queue.clear(ownerId: "me")
        #expect(await queue.pendingCount(ownerId: "me") == 0)
        #expect(await queue.pendingCount(ownerId: "someone-else") == 1)
    }

    @Test("Flushed entries are removed by id")
    func removesById() async {
        let queue = OfflineWriteQueue<TestEntry>(testStorageKey: UUID().uuidString, label: "test")
        await queue.enqueue(TestEntry(id: "a"))
        await queue.enqueue(TestEntry(id: "b", secondsFromNow: 1))

        await queue.remove(ids: ["a"])
        #expect(await queue.pending(ownerId: "me").map(\.id) == ["b"])
    }

    // MARK: Durability

    @Test("A relaunch finds everything that was parked before it")
    func survivesRelaunch() async {
        let directory = tempDirectory()
        let file = directory.appendingPathComponent("queue.json")

        let firstRun = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")
        await firstRun.enqueue(TestEntry(id: "parked-on-a-plane"))

        let secondRun = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")
        #expect(await secondRun.pending(ownerId: "me").map(\.id) == ["parked-on-a-plane"])
    }

    /// The regression this refactor exists for. The personal expense queue
    /// used to treat "cannot read" as "nothing there", then wrote an empty
    /// array over the user's parked mutations on the next save.
    @Test("An unreadable store is never overwritten")
    func unreadableStoreIsProtected() async {
        let directory = tempDirectory()
        let file = directory.appendingPathComponent("queue.json")
        writeRaw("{not json at all", to: file)

        let queue = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")
        #expect(await queue.isDiskUnreadable == true)

        let result = await queue.enqueue(TestEntry(id: "new-entry"))

        // In memory the new entry is live...
        #expect(result == .memoryOnly)
        #expect(await queue.pendingCount(ownerId: "me") == 1)
        // ...but the file we could not read is untouched.
        let onDisk = try? String(contentsOf: file, encoding: .utf8)
        #expect(onDisk == "{not json at all")
    }

    @Test("Once the store becomes readable, disk and memory merge instead of one winning")
    func recoveryMergesBothSides() async {
        let directory = tempDirectory()
        let file = directory.appendingPathComponent("queue.json")
        writeRaw("{still locked", to: file)

        let queue = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")
        await queue.enqueue(TestEntry(id: "enqueued-while-locked", secondsFromNow: 10))

        // The device unlocks: the same path now yields real entries.
        try? encoded([TestEntry(id: "was-on-disk", secondsFromNow: 0)]).write(to: file)

        let merged = await queue.pending(ownerId: "me").map(\.id)
        #expect(merged == ["was-on-disk", "enqueued-while-locked"])
        #expect(await queue.isDiskUnreadable == false)

        // And the merge is now durable.
        let reloaded = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")
        #expect(await reloaded.pendingCount(ownerId: "me") == 2)
    }

    @Test("Recovery does not duplicate an entry present on both sides")
    func recoveryDeduplicates() async {
        let directory = tempDirectory()
        let file = directory.appendingPathComponent("queue.json")
        writeRaw("garbage", to: file)

        let queue = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")
        await queue.enqueue(TestEntry(id: "same-doc"))
        try? encoded([TestEntry(id: "same-doc")]).write(to: file)

        #expect(await queue.pendingCount(ownerId: "me") == 1)
    }

    @Test("A missing file is an honest empty queue, not an unreadable one")
    func missingFileIsEmptyNotUnreadable() async {
        let file = tempDirectory().appendingPathComponent("never-written.json")
        let queue = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")

        #expect(await queue.isDiskUnreadable == false)
        #expect(await queue.pendingCount(ownerId: "me") == 0)
    }

    // MARK: Write failures

    @Test("A write that cannot reach disk keeps the entry in memory and says so")
    func failedWriteKeepsEntryAndFlags() async {
        // A path inside a directory that does not exist: encoding succeeds,
        // writing cannot.
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("queue.json")

        let queue = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")
        let result = await queue.enqueue(TestEntry(id: "still-usable"))

        #expect(result == .memoryOnly)
        #expect(await queue.pendingCount(ownerId: "me") == 1)
        #expect(await queue.lastPersistFailed == true)
    }

    @Test("A removal that cannot be written down is rolled back, so nothing is lost")
    func failedRemovalReverts() async {
        let directory = tempDirectory()
        let file = directory.appendingPathComponent("queue.json")

        let queue = OfflineWriteQueue<TestEntry>(fileURL: file, label: "test")
        await queue.enqueue(TestEntry(id: "a"))
        #expect(await queue.lastPersistFailed == false)

        // Storage goes away underneath us mid-session.
        try? FileManager.default.removeItem(at: directory)

        await queue.remove(ids: ["a"])
        #expect(await queue.pendingCount(ownerId: "me") == 1)
        #expect(await queue.lastPersistFailed == true)
    }
}

// MARK: - The two real queues, over the shared engine

@Suite("Expense and split queues keep their contracts")
struct QueueWrapperTests {

    @Test("Expense mutations validate by type")
    func expenseMutationValidation() {
        let add = OfflineExpenseMutation(userId: "u1", month: "2026-07", type: .add, expense: nil)
        #expect(add.isQueueable == false)

        let delete = OfflineExpenseMutation(userId: "u1", month: "2026-07", type: .delete, expenseId: "e1")
        #expect(delete.isQueueable == true)

        let monthless = OfflineExpenseMutation(userId: "u1", month: "", type: .delete, expenseId: "e1")
        #expect(monthless.isQueueable == false)
    }

    @Test("Expense mutations preserve a previous month and decode older queue entries")
    func expenseMutationPreviousMonthIsCodableCompatible() throws {
        let crossMonth = OfflineExpenseMutation(
            id: "m1",
            createdAt: Date(timeIntervalSinceReferenceDate: 0),
            userId: "u1",
            month: "2026-08",
            previousMonth: "2026-07",
            type: .delete,
            expenseId: "e1"
        )
        let roundTripped = try JSONDecoder().decode(
            OfflineExpenseMutation.self,
            from: JSONEncoder().encode(crossMonth)
        )
        #expect(roundTripped.previousMonth == "2026-07")

        let legacyData = Data(
            #"{"id":"m2","createdAt":0,"userId":"u1","month":"2026-07","type":"delete","expenseId":"e2"}"#.utf8
        )
        let legacy = try JSONDecoder().decode(OfflineExpenseMutation.self, from: legacyData)
        #expect(legacy.previousMonth == nil)
    }

    @Test("Split writes need a payload")
    func splitWriteValidation() {
        let settlement = SplitSettlement(
            id: "s1", fromUid: "me", toUid: "friend",
            amount: 10, currency: "USD", createdBy: "me"
        )
        let write = SplitPendingWrite(userId: "me", settlement: settlement)
        #expect(write.isQueueable == true)
        #expect(write.ownerId == "me")
        #expect(write.id == "s1")
    }

    @Test("The expense queue still parks, lists and clears by user")
    func expenseQueueRoundTrip() async {
        let queue = OfflineExpenseMutationQueue(
            userDefaults: .standard,
            storageKey: "wrapper-\(UUID().uuidString)"
        )
        let expense = Expense(
            id: "e1", userId: "u1", note: "Coffee",
            category: "food", amount: 12, currency: "USD",
            date: Date(), month: "2026-07", type: .expense
        )
        #expect(await queue.enqueue(
            OfflineExpenseMutation(id: "m1", userId: "u1", month: "2026-07", type: .add, expense: expense)
        ) == .persisted)
        #expect(await queue.enqueue(
            OfflineExpenseMutation(id: "m2", userId: "other", month: "2026-07", type: .delete, expenseId: "e9")
        ) == .persisted)

        #expect(await queue.pendingMutations(userId: "u1").map(\.id) == ["m1"])
        #expect(await queue.pendingCount(userId: "u1") == 1)

        await queue.remove(ids: ["m1"])
        #expect(await queue.pendingCount(userId: "u1") == 0)
        #expect(await queue.pendingCount(userId: "other") == 1)
    }

    @Test("Split queue forwards the durability result")
    func splitQueueReturnsDurabilityResult() async {
        let queue = SplitWriteQueue(testStorageKey: UUID().uuidString)
        let settlement = SplitSettlement(
            id: "s1", fromUid: "me", toUid: "friend",
            amount: 10, currency: "USD", createdBy: "me"
        )

        #expect(await queue.enqueue(SplitPendingWrite(userId: "me", settlement: settlement)) == .persisted)
        #expect(await queue.enqueue(SplitPendingWrite(userId: "me", settlement: settlement)) == .alreadyDurable)
    }
}
