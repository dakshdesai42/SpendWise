import Foundation

// MARK: - OfflineExpenseMutationQueue
//
// Personal expense changes made without a connection. Adds, edits and
// deletes park here on disk so the list can update instantly, then replay in
// order once the network returns.
//
// The durability rules live in `OfflineWriteQueue`, shared with the split
// write queue. Moving to it fixed a real data-loss path in this queue: it
// used to treat an unreadable file as an empty one, so a background launch
// on a locked device read nothing and then wrote `[]` straight over the
// user's parked mutations. Unreadable is now distinct from empty, and the
// store is protected until first unlock rather than while locked.

public enum OfflineExpenseMutationType: String, Codable, Sendable {
    case add
    case update
    case delete
}

public struct OfflineExpenseMutation: Identifiable, Codable, Sendable {
    public let id: String
    public let createdAt: Date
    public let userId: String
    public let month: String
    /// The document's month before an offline cross-month edit. Nil for
    /// adds, deletes, same-month edits, and queues written by older builds.
    public let previousMonth: String?
    public let type: OfflineExpenseMutationType
    public let expense: Expense?
    public let expenseId: String?

    public init(
        id: String = UUID().uuidString,
        createdAt: Date = Date(),
        userId: String,
        month: String,
        previousMonth: String? = nil,
        type: OfflineExpenseMutationType,
        expense: Expense? = nil,
        expenseId: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.userId = userId
        self.month = month
        self.previousMonth = previousMonth
        self.type = type
        self.expense = expense
        self.expenseId = expenseId
    }
}

extension OfflineExpenseMutation: OfflineQueueEntry {
    public var ownerId: String { userId }

    /// A mutation that cannot be replayed is rejected at the door rather
    /// than parked forever: adds and edits need an expense, deletes need an
    /// id, and everything needs a month to replay into.
    public var isQueueable: Bool {
        guard !month.isEmpty else { return false }
        switch type {
        case .add, .update:
            return expense != nil
        case .delete:
            return expenseId != nil
        }
    }
}

public actor OfflineExpenseMutationQueue {
    public static let shared = OfflineExpenseMutationQueue()

    private static let legacyDefaultsKey = "spendwise.offline.expense.mutations"

    private let queue: OfflineWriteQueue<OfflineExpenseMutation>

    public init(fileName: String = "offline_expense_mutations.json") {
        self.queue = OfflineWriteQueue(
            fileName: fileName,
            label: "OfflineQueue",
            legacyLoader: {
                guard let data = UserDefaults.standard.data(forKey: Self.legacyDefaultsKey) else {
                    return nil
                }
                return try? JSONDecoder().decode([OfflineExpenseMutation].self, from: data)
            },
            legacyCleanup: {
                UserDefaults.standard.removeObject(forKey: Self.legacyDefaultsKey)
            }
        )
    }

    /// Test-friendly initializer: an isolated file-based queue in a temp
    /// directory. `userDefaults` is retained for source compatibility with
    /// existing tests; the queue no longer stores anything there.
    public init(userDefaults: UserDefaults, storageKey: String) {
        self.queue = OfflineWriteQueue(
            testStorageKey: storageKey,
            label: "OfflineQueue"
        )
    }

    /// Whether the last write to disk failed — callers can surface this to
    /// warn the user that changes are only in memory.
    public var lastPersistFailed: Bool {
        get async { await queue.lastPersistFailed }
    }

    public func pendingMutations(userId: String) async -> [OfflineExpenseMutation] {
        await queue.pending(ownerId: userId)
    }

    public func pendingCount(userId: String) async -> Int {
        await queue.pendingCount(ownerId: userId)
    }

    @discardableResult
    public func enqueue(_ mutation: OfflineExpenseMutation) async -> OfflineQueueEnqueueResult {
        await queue.enqueue(mutation)
    }

    public func remove(ids: [String]) async {
        await queue.remove(ids: ids)
    }

    public func clear(userId: String) async {
        await queue.clear(ownerId: userId)
    }
}
