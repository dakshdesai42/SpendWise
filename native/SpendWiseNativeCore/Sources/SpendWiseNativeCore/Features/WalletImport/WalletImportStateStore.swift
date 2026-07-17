import Foundation

// MARK: - WalletImportStateStore
//
// Persists which wallet transactions have already been handled (approved or
// dismissed) plus the sync anchor, so re-fetching an overlapping window never
// resurfaces a transaction the user already dealt with. Keyed per user so
// switching accounts on one device doesn't leak review state.

public protocol WalletImportStateStore: AnyObject, Sendable {
    func handledTransactionIds(userId: String) -> Set<String>
    func markHandled(_ ids: Set<String>, userId: String)
    func syncAnchor(userId: String) -> Date?
    func setSyncAnchor(_ date: Date, userId: String)
}

// MARK: - UserDefaults-backed implementation

public final class UserDefaultsWalletImportStateStore: WalletImportStateStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "WalletImportStateStore")
    /// Keep the handled set bounded; ids older than the sync window can never
    /// resurface, so trimming the oldest entries is safe.
    private let maxStoredIds = 2000

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func idsKey(_ userId: String) -> String { "walletImport.handledIds.\(userId)" }
    private func anchorKey(_ userId: String) -> String { "walletImport.syncAnchor.\(userId)" }

    public func handledTransactionIds(userId: String) -> Set<String> {
        queue.sync {
            Set(defaults.stringArray(forKey: idsKey(userId)) ?? [])
        }
    }

    public func markHandled(_ ids: Set<String>, userId: String) {
        queue.sync {
            var all = Set(defaults.stringArray(forKey: idsKey(userId)) ?? [])
            all.formUnion(ids)
            var array = Array(all)
            if array.count > maxStoredIds {
                array = Array(array.suffix(maxStoredIds))
            }
            defaults.set(array, forKey: idsKey(userId))
        }
    }

    public func syncAnchor(userId: String) -> Date? {
        queue.sync {
            defaults.object(forKey: anchorKey(userId)) as? Date
        }
    }

    public func setSyncAnchor(_ date: Date, userId: String) {
        queue.sync {
            defaults.set(date, forKey: anchorKey(userId))
        }
    }
}

// MARK: - In-memory implementation (tests / previews)

public final class InMemoryWalletImportStateStore: WalletImportStateStore, @unchecked Sendable {
    private var ids: [String: Set<String>] = [:]
    private var anchors: [String: Date] = [:]
    private let queue = DispatchQueue(label: "InMemoryWalletImportStateStore")

    public init() {}

    public func handledTransactionIds(userId: String) -> Set<String> {
        queue.sync { ids[userId] ?? [] }
    }

    public func markHandled(_ newIds: Set<String>, userId: String) {
        queue.sync { ids[userId, default: []].formUnion(newIds) }
    }

    public func syncAnchor(userId: String) -> Date? {
        queue.sync { anchors[userId] }
    }

    public func setSyncAnchor(_ date: Date, userId: String) {
        queue.sync { anchors[userId] = date }
    }
}
