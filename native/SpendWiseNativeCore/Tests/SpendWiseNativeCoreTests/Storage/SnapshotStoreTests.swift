import Foundation
import Testing
@testable import SpendWiseNativeCore

// These caches hold the month's expenses, the whole Split ledger, the friend
// list and the cached profile. They used to sit in `UserDefaults.standard`,
// whose plist is included in device backups — so an unencrypted computer
// backup carried the user's entire financial history in readable form.
//
// What is locked in here: the data lands in a protected file, that file is
// excluded from backups, and a blob written by an older build is moved over
// AND removed from the defaults rather than merely copied.

@Suite("Snapshot store")
struct SnapshotStoreTests {

    private func tempStore() -> (SnapshotStore, URL) {
        let name = UUID().uuidString
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpendWiseSnapshots-\(name)", isDirectory: true)
        return (SnapshotStore.temporary(name), dir)
    }

    @Test("What was written comes back")
    func roundTrips() {
        let (store, _) = tempStore()
        store.write(Data("hello".utf8), for: "k")
        #expect(store.read("k") == Data("hello".utf8))
    }

    @Test("An absent key reads as nil, not a crash")
    func missingKeyIsNil() {
        let (store, _) = tempStore()
        #expect(store.read("nope") == nil)
    }

    @Test("Removal deletes the file")
    func removes() {
        let (store, dir) = tempStore()
        store.write(Data("x".utf8), for: "k")
        store.remove("k")
        #expect(store.read("k") == nil)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("k.json").path))
    }

    // MARK: The guarantees this type exists for

    @Test("The file is excluded from device backups")
    func excludedFromBackup() throws {
        let (store, dir) = tempStore()
        store.write(Data("sensitive".utf8), for: "k")

        let url = dir.appendingPathComponent("k.json")
        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test("The file never carries a protection class weaker than intended")
    func fileProtectionIsNotWeakened() throws {
        let (store, dir) = tempStore()
        store.write(Data("sensitive".utf8), for: "k")

        let url = dir.appendingPathComponent("k.json")
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let protection = attributes[.protectionKey] as? FileProtectionType

        // The SIMULATOR does not implement data protection, so it reports no
        // protection class at all and this assertion can only be meaningful on
        // a device. Asserting equality outright would fail every CI run and
        // teach everyone to ignore it, so: absent is tolerated, WRONG is not.
        //
        // The class we ask for is `completeUntilFirstUserAuthentication` —
        // readable after first unlock, so a background launch can still paint
        // from cache. That is the same trade-off OfflineWriteQueue settled on
        // after full protection made its background reads fail.
        if let protection {
            #expect(protection == .completeUntilFirstUserAuthentication)
        }
    }

    // MARK: Migration off UserDefaults

    @Test("A blob from an older build is adopted on first read")
    func adoptsLegacyBlob() {
        let suite = "SnapshotStoreMigration-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data("legacy".utf8), forKey: "k")
        let name = UUID().uuidString
        let store = SnapshotStore.temporary(name, legacyDefaults: defaults)

        #expect(store.read("k") == Data("legacy".utf8))
    }

    @Test("Adopting DELETES the defaults copy, so it stops riding along in backups")
    func adoptionRemovesLegacyCopy() {
        let suite = "SnapshotStoreMigration-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data("legacy".utf8), forKey: "k")
        let store = SnapshotStore.temporary(UUID().uuidString, legacyDefaults: defaults)
        _ = store.read("k")

        // The whole point: a copy left behind would keep the plaintext in the
        // backup-included plist forever.
        #expect(defaults.data(forKey: "k") == nil)
        // And it is still readable, now from the protected file.
        #expect(store.read("k") == Data("legacy".utf8))
    }

    @Test("The adopted blob is protected and backup-excluded like any other")
    func adoptedBlobGetsTheSameGuarantees() throws {
        let suite = "SnapshotStoreMigration-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("legacy".utf8), forKey: "k")

        let name = UUID().uuidString
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpendWiseSnapshots-\(name)", isDirectory: true)
        let store = SnapshotStore.temporary(name, legacyDefaults: defaults)
        _ = store.read("k")

        let url = dir.appendingPathComponent("k.json")
        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test("Clearing also erases a legacy copy that was never read")
    func removeClearsLegacyToo() {
        let suite = "SnapshotStoreMigration-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data("legacy".utf8), forKey: "k")
        let store = SnapshotStore.temporary(UUID().uuidString, legacyDefaults: defaults)

        // Sign-out on the first launch after upgrading: nothing ever read the
        // key, so adoption never ran. The old plist entry must still die.
        store.remove("k")
        #expect(defaults.data(forKey: "k") == nil)
    }

    @Test("A test store never reaches the real UserDefaults")
    func temporaryStoreIsIsolated() {
        // Regression guard: `temporary()` defaulting to `.standard` would make
        // a test miss read — and then DELETE — the developer's own cached data.
        let store = SnapshotStore.temporary()
        UserDefaults.standard.set(Data("real".utf8), forKey: "spendwise.test.canary")
        defer { UserDefaults.standard.removeObject(forKey: "spendwise.test.canary") }

        #expect(store.read("spendwise.test.canary") == nil)
        #expect(UserDefaults.standard.data(forKey: "spendwise.test.canary") != nil)
    }
}
