import Foundation

// MARK: - SplitWriteQueue
//
// Offline trip mode's backbone. A bill logged on a plane or a beach with no
// signal is REAL the moment it's entered: it stays in the local ledger,
// parks here on disk, and syncs when the connection returns. Splitwise
// loses these; SpendWise doesn't.
//
// Only creations queue (expenses + settlements) — they're the writes trips
// actually make offline, and creation by client-generated doc id is
// idempotent: flushing after the listener already delivered the doc is a
// harmless overwrite of identical data.
//
// The durability rules (unreadable ≠ empty, recovery merges, removals revert
// on failure) now live in `OfflineWriteQueue`, shared with the personal
// expense queue. This type is the split-shaped face of it.

public struct SplitPendingWrite: Identifiable, Codable, Sendable {
    public let id: String          // == the doc id it will create
    public let createdAt: Date
    public let userId: String
    public let expense: SplitExpense?
    public let settlement: SplitSettlement?

    public init(userId: String, expense: SplitExpense) {
        self.id = expense.id
        self.createdAt = Date()
        self.userId = userId
        self.expense = expense
        self.settlement = nil
    }

    public init(userId: String, settlement: SplitSettlement) {
        self.id = settlement.id
        self.createdAt = Date()
        self.userId = userId
        self.expense = nil
        self.settlement = settlement
    }
}

extension SplitPendingWrite: OfflineQueueEntry {
    public var ownerId: String { userId }
    /// A write with neither payload can never be replayed into anything.
    public var isQueueable: Bool { expense != nil || settlement != nil }
}

public actor SplitWriteQueue {
    public static let shared = SplitWriteQueue()

    private let queue: OfflineWriteQueue<SplitPendingWrite>

    public init(fileName: String = "offline_split_writes.json") {
        self.queue = OfflineWriteQueue(fileName: fileName, label: "SplitWriteQueue")
    }

    /// Test-friendly: an isolated, empty queue in a temp directory.
    public init(testStorageKey: String) {
        self.queue = OfflineWriteQueue(
            testStorageKey: "split-\(testStorageKey)",
            label: "SplitWriteQueue"
        )
    }

    public func pending(userId: String) async -> [SplitPendingWrite] {
        await queue.pending(ownerId: userId)
    }

    public func pendingCount(userId: String) async -> Int {
        await queue.pendingCount(ownerId: userId)
    }

    public func pendingIds(userId: String) async -> Set<String> {
        await queue.pendingIds(ownerId: userId)
    }

    @discardableResult
    public func enqueue(_ write: SplitPendingWrite) async -> OfflineQueueEnqueueResult {
        await queue.enqueue(write)
    }

    public func remove(ids: [String]) async {
        await queue.remove(ids: ids)
    }

    public func clear(userId: String) async {
        await queue.clear(ownerId: userId)
    }
}
