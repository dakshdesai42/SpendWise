import Foundation

// Single source of truth for app-group action payloads shared by the host app,
// Siri/App Intents, and the shipping widget extension.

public struct QuickEntryPayload: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var amount: Decimal
    public var merchant: String
    public var categoryKey: String?
    public var typeRawValue: String
    public var note: String
    public var date: Date

    public init(
        id: String = UUID().uuidString,
        amount: Decimal,
        merchant: String,
        categoryKey: String? = nil,
        typeRawValue: String = "expense",
        note: String = "",
        date: Date = Date()
    ) {
        self.id = id
        self.amount = amount
        self.merchant = merchant
        self.categoryKey = categoryKey
        self.typeRawValue = typeRawValue
        self.note = note
        self.date = date
    }
}

public struct WidgetBillActionPayload: Codable, Equatable, Sendable {
    public var ruleId: String
    public var dueDateEpoch: TimeInterval
    public var amount: Decimal
    public var currency: String
    public var name: String
    public var category: String

    public var dueDate: Date { Date(timeIntervalSince1970: dueDateEpoch) }

    public init(
        ruleId: String,
        dueDateEpoch: TimeInterval,
        amount: Decimal,
        currency: String,
        name: String,
        category: String
    ) {
        self.ruleId = ruleId
        self.dueDateEpoch = dueDateEpoch
        self.amount = amount
        self.currency = currency
        self.name = name
        self.category = category
    }
}

// MARK: - SharedActionQueue
//
// A crash-safe, cross-process queue for actions raised outside the host app
// (widget taps, Siri/App Intents) and applied by the app on next activation.
//
// TWO BUGS THIS REPLACES
//
// 1. THE LOCK WAS PER-PROCESS. The old implementation stored a JSON blob in a
//    shared-suite `UserDefaults` and serialised access with a `DispatchQueue`.
//    A DispatchQueue only orders work WITHIN one process — the widget
//    extension and the host app are separate processes. Their read-modify-
//    write cycles interleaved with no mutual exclusion at all, so a widget
//    enqueue landing during an app drain silently lost the entry. The
//    DispatchQueue made the code read as though this were handled.
//
//    Storage is now a file in the App Group container, and every access runs
//    under `NSFileCoordinator`, which IS a cross-process lock.
//
// 2. DRAINING DESTROYED WORK BEFORE IT WAS SAFE. `drain()` returned the items
//    and deleted them in the same breath. If the app was killed or crashed
//    between that call and the entries reaching Firestore, they were gone —
//    a quick-entry the user watched themselves record, permanently lost.
//
//    Draining is now two-phase: `drain()` moves entries to an in-flight area
//    and hands them over; `acknowledge()` deletes them only once the caller
//    has committed. Anything left in flight past `staleClaimInterval` (an app
//    that died mid-apply) is re-offered on the next drain.
//
//    That trades at-most-once for at-least-once. For money that is the right
//    direction: a duplicate is visible and fixable, a silent loss is neither.
//    `QuickEntryPayload` carries a stable `id` so consumers can dedupe.

/// An entry handed to a consumer, still held by the queue until the consumer
/// says what happened to it.
public struct ClaimedAction<Payload: Codable>: Sendable where Payload: Sendable {
    public let id: String
    public let payload: Payload

    public init(id: String, payload: Payload) {
        self.id = id
        self.payload = payload
    }
}

/// One queued action plus the bookkeeping the queue needs. The payload types
/// stay untouched; identity and claim state live out here.
private struct QueueEnvelope<Payload: Codable>: Codable {
    var id: String
    var payload: Payload
    /// Non-nil ⇒ handed to a consumer that has not acknowledged yet.
    var claimedAt: Date?
}

private struct QueueFile<Payload: Codable>: Codable {
    var entries: [QueueEnvelope<Payload>]

    init(entries: [QueueEnvelope<Payload>] = []) {
        self.entries = entries
    }
}

// `Payload: Codable & Sendable`, not just `Codable`.
//
// The queue hands payloads across process boundaries (app ⇄ widget ⇄ App
// Intents) and out of `drain()` as `ClaimedAction<Payload>`, which already
// required `Sendable`. Leaving the class generic unconstrained was a warning
// in Swift 5 mode and is an error under Swift 6 — correctly, since nothing
// otherwise stopped a non-Sendable payload being carried between isolation
// domains. Both concrete payloads already conform.
public final class SharedActionQueue<Payload: Codable & Sendable>: @unchecked Sendable {
    public static var appGroupID: String { WidgetSnapshotData.appGroupID }

    /// How long a claimed-but-unacknowledged entry is presumed in flight
    /// before it is offered again. Longer than any plausible apply, short
    /// enough that a crash doesn't strand an entry for a whole session.
    public static var staleClaimInterval: TimeInterval { 300 }

    private let key: String
    private let directory: URL?
    /// Retained only to migrate anything the previous implementation left
    /// behind. Never written to.
    private let legacyDefaults: UserDefaults?
    /// Guards against re-entrancy inside THIS process. Cross-process
    /// exclusion is `NSFileCoordinator`'s job, not this queue's.
    private let localLock = NSLock()

    public init(
        key: String,
        directory: URL? = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedActionQueue.appGroupID
        ),
        legacyDefaults: UserDefaults? = UserDefaults(suiteName: SharedActionQueue.appGroupID)
    ) {
        self.key = key
        self.directory = directory
        self.legacyDefaults = legacyDefaults
    }

    private var fileURL: URL? {
        directory?.appendingPathComponent("\(key).queue.json")
    }

    // MARK: Public API

    public func enqueue(_ payload: Payload) {
        mutate { file in
            file.entries.append(
                QueueEnvelope(id: UUID().uuidString, payload: payload, claimedAt: nil)
            )
        }
    }

    /// Enqueue unless an equivalent action is already outstanding.
    ///
    /// The duplicate test runs INSIDE the file-coordination barrier, so the
    /// check and the append are one atomic step. Testing beforehand and
    /// appending after — which is what the widget used to do against raw
    /// UserDefaults — leaves a window where two taps both see an empty queue
    /// and both append, paying a bill twice.
    public func enqueue(_ payload: Payload, unless isDuplicate: @escaping (Payload) -> Bool) {
        mutate { file in
            guard !file.entries.contains(where: { isDuplicate($0.payload) }) else { return }
            file.entries.append(
                QueueEnvelope(id: UUID().uuidString, payload: payload, claimedAt: nil)
            )
        }
    }

    /// Drops everything, queued and in flight. Used on sign-out so one
    /// account's pending actions can never be applied to the next.
    public func clear() {
        mutate { file in file.entries.removeAll() }
    }

    /// Hands over every unclaimed entry, plus any earlier claim that has gone
    /// stale, and marks them all in flight.
    ///
    /// The caller MUST resolve each claim: `acknowledge` what it committed,
    /// `release` what it could not. Anything neither acknowledged nor
    /// released is re-offered once `staleClaimInterval` has passed, which is
    /// what makes a crash mid-apply recoverable rather than fatal.
    @discardableResult
    public func drain() -> [ClaimedAction<Payload>] {
        var claimed: [ClaimedAction<Payload>] = []
        mutate { file in
            let now = Date()
            for index in file.entries.indices {
                let claimedAt = file.entries[index].claimedAt
                let isStale = claimedAt.map {
                    now.timeIntervalSince($0) > Self.staleClaimInterval
                } ?? false
                guard claimedAt == nil || isStale else { continue }
                file.entries[index].claimedAt = now
                claimed.append(
                    ClaimedAction(id: file.entries[index].id, payload: file.entries[index].payload)
                )
            }
        }
        return claimed
    }

    /// Committed for good — drop these entries.
    public func acknowledge(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let doomed = Set(ids)
        mutate { file in
            file.entries.removeAll { doomed.contains($0.id) }
        }
    }

    /// Could not be applied (offline, transient failure). Returns them to the
    /// pending pool so the next drain offers them again immediately, keeping
    /// their original id — re-enqueuing instead would mint a new id and make
    /// the entry undedupable against a partial success.
    public func release(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let freed = Set(ids)
        mutate { file in
            for index in file.entries.indices where freed.contains(file.entries[index].id) {
                file.entries[index].claimedAt = nil
            }
        }
    }

    /// Entries not yet acknowledged — queued or in flight.
    public var count: Int {
        var result = 0
        mutate { file in result = file.entries.count }
        return result
    }

    // MARK: Storage

    /// Read-modify-write under a cross-process file coordination barrier.
    private func mutate(_ body: (inout QueueFile<Payload>) -> Void) {
        localLock.lock()
        defer { localLock.unlock() }
        guard let fileURL else { return }

        var coordinatorError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: fileURL,
            options: [],
            error: &coordinatorError
        ) { url in
            var file = Self.read(at: url)
            Self.migrateLegacyEntries(into: &file, key: key, defaults: legacyDefaults)
            body(&file)
            Self.write(file, to: url)
        }
    }

    private static func read(at url: URL) -> QueueFile<Payload> {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(QueueFile<Payload>.self, from: data)
        else { return QueueFile() }
        return decoded
    }

    private static func write(_ file: QueueFile<Payload>, to url: URL) {
        guard let data = try? JSONEncoder().encode(file) else { return }
        // .atomic so a kill mid-write can never leave a truncated queue —
        // the reader either sees the old file or the new one.
        try? data.write(to: url, options: .atomic)
    }

    /// Carries over anything the UserDefaults-backed implementation left
    /// queued, so an upgrade doesn't drop entries a user already recorded.
    /// Runs at most once: the defaults key is cleared on success.
    private static func migrateLegacyEntries(
        into file: inout QueueFile<Payload>,
        key: String,
        defaults: UserDefaults?
    ) {
        guard let defaults, let data = defaults.data(forKey: key) else { return }
        defer { defaults.removeObject(forKey: key) }
        guard let legacy = try? JSONDecoder().decode([Payload].self, from: data) else { return }
        file.entries.append(
            contentsOf: legacy.map {
                QueueEnvelope(id: UUID().uuidString, payload: $0, claimedAt: nil)
            }
        )
    }
}

public enum SharedActionQueues {
    public static let quickEntryKey = "quick_entry_queue"
    public static let billActionKey = "widget_bill_action_queue"

    public static func quickEntries() -> SharedActionQueue<QuickEntryPayload> {
        SharedActionQueue(key: quickEntryKey)
    }

    public static func billActions() -> SharedActionQueue<WidgetBillActionPayload> {
        SharedActionQueue(key: billActionKey)
    }
}
