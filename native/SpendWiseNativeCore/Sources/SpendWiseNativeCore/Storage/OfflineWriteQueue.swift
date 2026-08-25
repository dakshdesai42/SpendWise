import Foundation

// MARK: - OfflineWriteQueue
//
// One durable, on-disk write queue, shared by every feature that has to make
// a change REAL before the network has agreed to it — personal expense
// mutations and offline trip-mode split writes today.
//
// It exists because those two queues used to be separate implementations
// with different guarantees, and the weaker one could lose data:
//
//   * SplitWriteQueue refused to persist while its file was unreadable, and
//     used `.completeFileProtectionUntilFirstUserAuthentication` so a
//     background wake before first unlock could still read it.
//   * OfflineExpenseMutationQueue used `.completeFileProtection` and treated
//     an unreadable file as an empty queue — so a background launch on a
//     locked device read nothing, then persisted `[]` straight over the
//     user's parked mutations.
//
// This type takes the strongest behaviour from each:
//
//   1. Unreadable ≠ empty. A file that exists but won't decode sets
//      `diskUnreadable`, and while that flag is set persisting is FORBIDDEN.
//   2. Recovery merges. The next access retries the load and unions it with
//      anything enqueued in the meantime, so neither side is lost.
//   3. Removals revert on a genuine write failure, so the in-memory queue
//      never claims to have flushed something that is still on disk.
//   4. One entry per id — replaying a flush can never duplicate a write.

// MARK: Entry contract

/// A queued write. `id` is the document id the entry will create or affect,
/// which is what makes replay idempotent: flushing twice overwrites
/// identical data rather than creating a second record.
public protocol OfflineQueueEntry: Codable, Sendable, Identifiable where ID == String {
    var createdAt: Date { get }
    /// The account this entry belongs to. Entries are always filtered by it,
    /// so a second account on the same device can never flush the first's.
    var ownerId: String { get }
    /// Per-payload sanity check, applied at enqueue time. An entry that
    /// cannot be replayed usefully is rejected rather than parked forever.
    var isQueueable: Bool { get }
}

/// What happened when a caller tried to park a write for later replay.
///
/// Accepted writes deliberately remain usable in memory when disk is
/// temporarily unavailable. The result makes that durability boundary
/// explicit so callers can avoid promising that a memory-only change is
/// safe across an app termination.
public enum OfflineQueueEnqueueResult: Sendable, Equatable {
    /// A new entry was accepted and the complete queue reached disk.
    case persisted
    /// An entry with this id was already present in a durable queue.
    case alreadyDurable
    /// The entry is accepted for this process, but is not currently on disk.
    case memoryOnly
    /// The entry failed the queue contract and was not accepted.
    case rejected

    public var isDurable: Bool {
        switch self {
        case .persisted, .alreadyDurable:
            return true
        case .memoryOnly, .rejected:
            return false
        }
    }

    public var isAccepted: Bool {
        self != .rejected
    }
}

// MARK: Queue

public actor OfflineWriteQueue<Entry: OfflineQueueEntry> {
    private let fileURL: URL
    private let label: String
    private var entries: [Entry]

    /// True while the file exists but could not be decoded — a background
    /// wake before first unlock, or transient I/O. Persisting is blocked
    /// until a later load succeeds, because overwriting a file we could not
    /// read would destroy whatever it holds.
    private var diskUnreadable: Bool

    /// True when the last write to disk genuinely failed (not merely blocked
    /// by `diskUnreadable`). Callers can surface this to warn the user.
    public private(set) var lastPersistFailed = false

    private enum PersistOutcome {
        case written
        /// Deliberately skipped to protect an unreadable file. Not a failure.
        case blocked
        case failed
    }

    // MARK: Init

    /// Production: a file in Application Support, optionally adopting a
    /// legacy store on first run.
    ///
    /// - Parameters:
    ///   - legacyLoader: called only when the file yields no entries and is
    ///     readable. Returning a non-empty array adopts and persists it.
    ///   - legacyCleanup: called only after adopted entries are safely on
    ///     disk, so a failed migration can be retried next launch.
    public init(
        fileName: String,
        label: String,
        legacyLoader: (@Sendable () -> [Entry]?)? = nil,
        legacyCleanup: (@Sendable () -> Void)? = nil
    ) {
        let directory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("SpendWise", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName)
        self.fileURL = url
        self.label = label

        if let loaded = Self.loadFromDisk(fileURL: url) {
            self.entries = loaded
            self.diskUnreadable = false
        } else {
            self.entries = []
            self.diskUnreadable = true
        }

        // Legacy adoption is only safe when the file is readable and empty —
        // otherwise we would be merging into state we cannot see.
        if !diskUnreadable, entries.isEmpty, let legacy = legacyLoader?(), !legacy.isEmpty {
            self.entries = legacy
            if Self.write(legacy, to: url) {
                legacyCleanup?()
            } else {
                self.lastPersistFailed = true
            }
        }
    }

    /// Tests: an isolated, empty queue under a temp directory.
    public init(testStorageKey: String, label: String) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpendWiseTests-\(testStorageKey)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("queue.json")
        try? FileManager.default.removeItem(at: url)
        self.fileURL = url
        self.label = label
        self.entries = []
        self.diskUnreadable = false
    }

    /// Tests: an exact file location, so unreadable and unwritable stores can
    /// be exercised directly. Does not delete an existing file.
    init(fileURL: URL, label: String) {
        self.fileURL = fileURL
        self.label = label
        if let loaded = Self.loadFromDisk(fileURL: fileURL) {
            self.entries = loaded
            self.diskUnreadable = false
        } else {
            self.entries = []
            self.diskUnreadable = true
        }
    }

    // MARK: Reads

    public func pending(ownerId: String) -> [Entry] {
        recoverDiskIfNeeded()
        return entries
            .filter { $0.ownerId == ownerId }
            .sorted { $0.createdAt < $1.createdAt }
    }

    public func pendingCount(ownerId: String) -> Int {
        recoverDiskIfNeeded()
        return entries.reduce(into: 0) { total, entry in
            if entry.ownerId == ownerId { total += 1 }
        }
    }

    public func pendingIds(ownerId: String) -> Set<String> {
        recoverDiskIfNeeded()
        return Set(entries.filter { $0.ownerId == ownerId }.map(\.id))
    }

    /// Visible for tests and diagnostics: true when the store could not be
    /// read and is being protected from overwrite.
    public var isDiskUnreadable: Bool { diskUnreadable }

    // MARK: Writes

    /// Returns whether this entry is durably parked, only held in memory, or
    /// rejected. A duplicate is `alreadyDurable` only when the existing
    /// queue is known to be safely persisted; otherwise it is `memoryOnly`.
    @discardableResult
    public func enqueue(_ entry: Entry) -> OfflineQueueEnqueueResult {
        recoverDiskIfNeeded()
        guard !entry.ownerId.isEmpty, entry.isQueueable else {
            log("rejected entry \(entry.id): not queueable")
            return .rejected
        }
        if entries.contains(where: { $0.id == entry.id }) {
            return diskUnreadable || lastPersistFailed ? .memoryOnly : .alreadyDurable
        }
        entries.append(entry)
        // Deliberately NOT persistOrRevert: if the write fails, keeping the
        // entry in memory means it can still flush this session. Dropping it
        // would lose the user's change outright, which is strictly worse.
        switch persist() {
        case .written:
            return .persisted
        case .blocked, .failed:
            return .memoryOnly
        }
    }

    public func remove(ids: [String]) {
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        let snapshot = entries
        entries.removeAll { idSet.contains($0.id) }
        _ = persistOrRevert(snapshot: snapshot)
    }

    public func clear(ownerId: String) {
        let snapshot = entries
        entries.removeAll { $0.ownerId == ownerId }
        _ = persistOrRevert(snapshot: snapshot)
    }

    // MARK: Disk

    /// Retries a failed initial load — by the time anything touches the queue
    /// the device has usually been unlocked — and merges what was on disk
    /// with whatever was enqueued in the meantime. Neither side is lost.
    private func recoverDiskIfNeeded() {
        guard diskUnreadable else { return }
        guard let loaded = Self.loadFromDisk(fileURL: fileURL) else { return }
        let known = Set(entries.map(\.id))
        entries.append(contentsOf: loaded.filter { !known.contains($0.id) })
        diskUnreadable = false
        _ = persist()
    }

    /// Reverts in-memory state when a write genuinely fails, so callers are
    /// never told a removal succeeded while the entry is still on disk. A
    /// write that was *blocked* to protect an unreadable file is not a
    /// failure and does not revert.
    @discardableResult
    private func persistOrRevert(snapshot: [Entry]) -> Bool {
        switch persist() {
        case .written, .blocked:
            return true
        case .failed:
            entries = snapshot
            return false
        }
    }

    private func persist() -> PersistOutcome {
        guard !diskUnreadable else { return .blocked }
        if Self.write(entries, to: fileURL) {
            lastPersistFailed = false
            return .written
        }
        lastPersistFailed = true
        log("persist failed")
        return .failed
    }

    private static func write(_ entries: [Entry], to fileURL: URL) -> Bool {
        do {
            let data = try JSONEncoder().encode(entries)
            // Readable after first unlock, including locked background wakes.
            // Full protection made the store unreadable to a background
            // launch, which then wrote an empty array over parked entries.
            try data.write(
                to: fileURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            return true
        } catch {
            return false
        }
    }

    /// nil means the file exists but could not be read — protection, or a
    /// truncated write. Distinct from "no file yet", which is an honest
    /// empty queue.
    private static func loadFromDisk(fileURL: URL) -> [Entry]? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode([Entry].self, from: data)
        } catch {
            return nil
        }
    }

    private func log(_ message: String) {
        #if DEBUG
        print("[\(label)] \(message)")
        #endif
    }
}
