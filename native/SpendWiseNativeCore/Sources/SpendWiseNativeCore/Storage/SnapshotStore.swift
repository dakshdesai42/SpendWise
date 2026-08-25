import Foundation

// MARK: - SnapshotStore
//
// Where the read caches live on disk.
//
// They used to live in `UserDefaults.standard`, which is the wrong container
// for this content. What these caches hold is not a preference — it is the
// month's expenses, the entire Split ledger (bills, payments, who owes whom),
// the friend list with display names, and the cached profile. Two concrete
// problems followed:
//
//   1. BACKUPS. `Library/Preferences/*.plist` is included in device backups.
//      A user who backs up to a computer WITHOUT "Encrypt local backup"
//      ticked ends up with their entire financial history sitting in a plist
//      on that computer, readable with `plutil -p`. Nothing in the app hinted
//      at that. These are caches of server state, so nothing is lost by
//      keeping them out of backups entirely — they rehydrate on next launch.
//
//   2. PROTECTION CLASS. The app container defaults to
//      `completeUntilFirstUserAuthentication`, so the plist was not
//      unprotected — but the class was inherited rather than chosen, and
//      `UserDefaults` gives no way to state it. Writing the file directly
//      makes the decision explicit and reviewable.
//
// This deliberately mirrors `OfflineWriteQueue`, which already writes its
// entries as protected files for the same reasons. The queue (writes not yet
// sent) was protected; the caches (everything already read) were not — the
// gap was an oversight, not a decision.

/// A directory of protected, backup-excluded JSON blobs, addressed by key.
public struct SnapshotStore: Sendable {

    /// The app's real store: `Application Support/SpendWise/Snapshots`.
    public static let shared = SnapshotStore(
        directory: FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("SpendWise/Snapshots", isDirectory: true)
    )

    /// An isolated store under the temp directory, for tests.
    ///
    /// `legacyDefaults: nil` matters: with the default of `.standard` a test
    /// miss would fall through to the real app's `UserDefaults`, reading the
    /// developer's own cached data and — worse — deleting it during the
    /// migration step.
    public static func temporary(
        _ name: String = UUID().uuidString,
        legacyDefaults: UserDefaults? = nil
    ) -> SnapshotStore {
        SnapshotStore(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("SpendWiseSnapshots-\(name)", isDirectory: true),
            legacyDefaults: legacyDefaults
        )
    }

    /// Nil only if Application Support cannot be located, which would mean a
    /// broken container. Reads return nil and writes no-op rather than trap —
    /// a cache that cannot persist should cost a slow launch, never a crash.
    private let directory: URL?

    /// Legacy `UserDefaults` to migrate away from on first touch of a key.
    private let legacyDefaults: UserDefaults?

    init(directory: URL?, legacyDefaults: UserDefaults? = .standard) {
        self.directory = directory
        self.legacyDefaults = legacyDefaults
    }

    private func url(for key: String) -> URL? {
        // Keys are dotted identifiers ("spendwise.home.snapshot"), safe as
        // filenames, but sanitise anyway so a future key with a slash cannot
        // escape the directory.
        let safe = key.replacingOccurrences(of: "/", with: "_")
        return directory?.appendingPathComponent("\(safe).json", isDirectory: false)
    }

    // MARK: Reads

    public func read(_ key: String) -> Data? {
        guard let url = url(for: key) else { return nil }
        if let data = try? Data(contentsOf: url) { return data }
        return adoptLegacy(key)
    }

    /// One-time migration: a blob written by a build that used `UserDefaults`
    /// is moved into the protected file and REMOVED from the defaults.
    ///
    /// The removal is the point. Copying without deleting would leave the
    /// plaintext copy in the backup-included plist forever, which is the
    /// problem this store exists to solve.
    private func adoptLegacy(_ key: String) -> Data? {
        guard let legacyDefaults, let data = legacyDefaults.data(forKey: key) else { return nil }
        write(data, for: key)
        legacyDefaults.removeObject(forKey: key)
        return data
    }

    // MARK: Writes

    public func write(_ data: Data, for key: String) {
        guard let directory, let url = url(for: key) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try data.write(
                to: url,
                // Readable after first unlock so a background launch can still
                // paint from cache; matches OfflineWriteQueue, which learned
                // that full protection makes background reads fail.
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            excludeFromBackup(url)
        } catch {
            // A cache that cannot be written is a slow next launch, nothing
            // more. The screen still paints from the network.
        }
    }

    /// Keeps a user's financial history out of unencrypted device backups.
    /// Safe precisely because everything here is a cache of server state.
    private func excludeFromBackup(_ url: URL) {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }

    // MARK: Removal

    public func remove(_ key: String) {
        if let url = url(for: key) {
            try? FileManager.default.removeItem(at: url)
        }
        // Also clear any legacy copy, so signing out on the first launch
        // after upgrading erases the old plist entry rather than leaving it
        // for the migration to resurrect.
        legacyDefaults?.removeObject(forKey: key)
    }
}
