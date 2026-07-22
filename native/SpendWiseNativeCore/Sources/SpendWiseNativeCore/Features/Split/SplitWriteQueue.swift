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

public actor SplitWriteQueue {
    public static let shared = SplitWriteQueue()

    private let fileURL: URL
    private var writes: [SplitPendingWrite] = []
    /// True while the on-disk queue exists but couldn't be read (e.g. a
    /// background wake before first unlock, with the file still protected).
    /// While set, persisting is FORBIDDEN — overwriting a file we couldn't
    /// read would destroy the parked offline bills it holds.
    private var diskUnreadable = false

    public init(fileName: String = "offline_split_writes.json") {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("SpendWise", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent(fileName)
        if let loaded = Self.loadFromDisk(fileURL: self.fileURL) {
            self.writes = loaded
        } else {
            self.writes = []
            self.diskUnreadable = true
        }
    }

    /// Retries the failed initial load (the device has usually been unlocked
    /// by the time anything touches the queue) and merges disk entries with
    /// whatever was enqueued in the meantime. Nothing is lost either way.
    private func recoverDiskIfNeeded() {
        guard diskUnreadable else { return }
        guard let loaded = Self.loadFromDisk(fileURL: fileURL) else { return }
        let known = Set(writes.map(\.id))
        writes.append(contentsOf: loaded.filter { !known.contains($0.id) })
        diskUnreadable = false
        persist()
    }

    /// Test-friendly: an isolated, empty queue in a temp directory.
    public init(testStorageKey: String) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpendWiseTests-split-\(testStorageKey)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent("writes.json")
        try? FileManager.default.removeItem(at: self.fileURL)
        self.writes = []
    }

    public func pending(userId: String) -> [SplitPendingWrite] {
        recoverDiskIfNeeded()
        return writes
            .filter { $0.userId == userId }
            .sorted { $0.createdAt < $1.createdAt }
    }

    public func pendingCount(userId: String) -> Int {
        recoverDiskIfNeeded()
        return writes.filter { $0.userId == userId }.count
    }

    public func pendingIds(userId: String) -> Set<String> {
        recoverDiskIfNeeded()
        return Set(writes.filter { $0.userId == userId }.map(\.id))
    }

    public func enqueue(_ write: SplitPendingWrite) {
        recoverDiskIfNeeded()
        guard write.expense != nil || write.settlement != nil, !write.userId.isEmpty else { return }
        // One entry per doc id — retries must never duplicate.
        guard !writes.contains(where: { $0.id == write.id }) else { return }
        writes.append(write)
        persist()
    }

    public func remove(ids: [String]) {
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        writes.removeAll { idSet.contains($0.id) }
        persist()
    }

    public func clear(userId: String) {
        writes.removeAll { $0.userId == userId }
        persist()
    }

    private func persist() {
        // NEVER overwrite a file we couldn't read — it still holds bills.
        guard !diskUnreadable else { return }
        do {
            let data = try JSONEncoder().encode(writes)
            // Readable after first unlock (including locked background
            // wakes). Full protection made the queue unreadable to a
            // background launch, which then persisted an empty array over
            // the parked trip bills.
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            #if DEBUG
            print("[SplitWriteQueue] persist failed: \(error.localizedDescription)")
            #endif
        }
    }

    /// nil = the file exists but couldn't be read (protection, transient
    /// I/O). Distinct from "no file yet", which is an honest empty queue.
    private static func loadFromDisk(fileURL: URL) -> [SplitPendingWrite]? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode([SplitPendingWrite].self, from: data)
        } catch {
            return nil
        }
    }
}
