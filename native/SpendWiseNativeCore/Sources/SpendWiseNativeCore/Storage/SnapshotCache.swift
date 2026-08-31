import Foundation

// MARK: - SnapshotCache
//
// The shared mechanism behind "the screen paints instantly on a cold
// launch". Each feature persists the raw ingredients of its last successful
// load; on the next launch the view hydrates from disk in milliseconds and
// draws fully formed while the network refresh runs behind the sync strip.
//
// Two rules, in one place instead of copied per feature:
//
//   1. A snapshot is only returned when it belongs to the caller — the
//      `matches` predicate carries the owner check (user, and month where it
//      applies), so another account or a stale month can never paint.
//   2. A blob that fails to decode is PURGED rather than left to fail
//      forever. Model shapes change between releases; a snapshot written by
//      an older build should cost one slow launch, not every launch.
//
// Storage is `SnapshotStore` — protected, backup-excluded files — not
// `UserDefaults`. See that type for why.

public struct SnapshotCache<Value: Codable & Sendable>: Sendable {
    public let key: String

    public init(key: String) {
        self.key = key
    }

    /// - Parameter matches: ownership/freshness check. A snapshot that fails
    ///   it is left on disk (it may belong to another account that is about
    ///   to sign back in) but is not returned.
    public func load(
        from store: SnapshotStore,
        matching matches: (Value) -> Bool
    ) -> Value? {
        guard let data = store.read(key) else { return nil }
        guard let snapshot = try? JSONDecoder().decode(Value.self, from: data) else {
            // Undecodable means a stale schema or a truncated write. Drop it
            // so the next save can succeed cleanly.
            store.remove(key)
            return nil
        }
        return matches(snapshot) ? snapshot : nil
    }

    public func save(_ value: Value, to store: SnapshotStore) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        store.write(data, for: key)
    }

    public func clear(_ store: SnapshotStore) {
        store.remove(key)
    }
}
