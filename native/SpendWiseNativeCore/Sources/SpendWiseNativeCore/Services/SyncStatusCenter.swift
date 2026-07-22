import Foundation
import Observation

// MARK: - SyncStatusCenter
//
// The single source of truth for "is my data safe?" — every feature
// reports writes here instead of growing its own banner/spinner/message.
// The UI reads ONE state from ONE place (SyncStatusStrip at the app root):
//
//   - offline          → "You're offline" banner (with saved-change count)
//   - writes in flight → quiet "Syncing…" pill
//   - otherwise        → nothing. Silence is the success state.

@MainActor
@Observable
public final class SyncStatusCenter {
    public static let shared = SyncStatusCenter()

    /// Network writes currently in flight (optimistic writes confirming).
    public private(set) var inFlightWrites = 0

    /// Mutations parked in offline queues, waiting for a connection.
    /// Multiple features queue independently (personal expenses, split
    /// writes) — the banner shows their SUM, so reporters use domains
    /// instead of clobbering each other.
    public private(set) var pendingOfflineCount = 0

    private var pendingByDomain: [String: Int] = [:]

    public init() {}

    public func beginWrite() {
        inFlightWrites += 1
    }

    public func endWrite() {
        inFlightWrites = max(0, inFlightWrites - 1)
    }

    /// Convenience: wraps an async write so begin/end can never unbalance.
    public func track<T>(_ operation: () async throws -> T) async rethrows -> T {
        beginWrite()
        defer { endWrite() }
        return try await operation()
    }

    public func reportPendingOffline(_ count: Int, domain: String = "expenses") {
        pendingByDomain[domain] = max(0, count)
        pendingOfflineCount = pendingByDomain.values.reduce(0, +)
    }
}
