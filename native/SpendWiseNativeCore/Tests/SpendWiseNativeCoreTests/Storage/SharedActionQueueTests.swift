import Foundation
import Testing
@testable import SpendWiseShared

/// Tests for the crash-safe, cross-process action queue.
///
/// The queue holds quick-entries raised from Siri/widgets before the app has
/// persisted them, so a bug here loses money the user watched themselves
/// record. Every test below is a scenario that previously lost or duplicated
/// an entry.
struct SharedActionQueueTests {

    /// Each test gets its own directory so cases can't see each other's files.
    private func makeQueue(
        key: String = "test_queue",
        legacy: UserDefaults? = nil
    ) -> (SharedActionQueue<QuickEntryPayload>, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swq-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (SharedActionQueue(key: key, directory: dir, legacyDefaults: legacy), dir)
    }

    private func entry(_ merchant: String, _ amount: Decimal = 10) -> QuickEntryPayload {
        QuickEntryPayload(amount: amount, merchant: merchant)
    }

    // MARK: Basics

    @Test
    func enqueueThenDrainReturnsEverything() {
        let (queue, _) = makeQueue()
        queue.enqueue(entry("Coffee"))
        queue.enqueue(entry("Lunch"))

        let claimed = queue.drain()
        #expect(claimed.count == 2)
        #expect(claimed.map(\.payload.merchant).sorted() == ["Coffee", "Lunch"])
    }

    @Test
    func drainOnAnEmptyQueueIsHarmless() {
        let (queue, _) = makeQueue()
        #expect(queue.drain().isEmpty)
        queue.acknowledge([])
        queue.release([])
        #expect(queue.count == 0)
    }

    // MARK: The crash-loss bug

    /// THE BUG THIS REPLACES: `drain()` used to delete entries as it returned
    /// them. If the app died before those entries reached Firestore they were
    /// gone. Draining must not destroy anything until it is acknowledged.
    @Test
    func entriesSurviveADrainThatIsNeverAcknowledged() {
        let (queue, dir) = makeQueue()
        queue.enqueue(entry("Coffee"))

        _ = queue.drain()          // handed over…
        // …and the process dies here. A brand-new queue over the same storage
        // is what the next launch sees.
        let reopened = SharedActionQueue<QuickEntryPayload>(
            key: "test_queue", directory: dir, legacyDefaults: nil
        )
        #expect(reopened.count == 1, "an unacknowledged entry must not be lost")
    }

    @Test
    func acknowledgedEntriesAreGoneForGood() {
        let (queue, _) = makeQueue()
        queue.enqueue(entry("Coffee"))

        let claimed = queue.drain()
        queue.acknowledge(claimed.map(\.id))

        #expect(queue.count == 0)
        #expect(queue.drain().isEmpty)
    }

    @Test
    func releasedEntriesAreOfferedAgainImmediately() {
        let (queue, _) = makeQueue()
        queue.enqueue(entry("Coffee"))

        let first = queue.drain()
        queue.release(first.map(\.id))          // offline — try later

        let second = queue.drain()
        #expect(second.count == 1)
        #expect(second.first?.payload.merchant == "Coffee")
        // Identity is preserved across the retry, so a partial success can be
        // deduped rather than double-applied.
        #expect(second.first?.id == first.first?.id)
    }

    /// A partial apply must resolve each entry independently: what committed
    /// disappears, what failed comes back. This is the shape of the real
    /// drain loop in NativeAppHostView.
    @Test
    func partialSuccessKeepsOnlyTheFailures() {
        let (queue, _) = makeQueue()
        queue.enqueue(entry("Committed"))
        queue.enqueue(entry("Failed"))

        let claimed = queue.drain()
        let committed = claimed.filter { $0.payload.merchant == "Committed" }
        let failed = claimed.filter { $0.payload.merchant == "Failed" }
        queue.acknowledge(committed.map(\.id))
        queue.release(failed.map(\.id))

        let remaining = queue.drain()
        #expect(remaining.count == 1)
        #expect(remaining.first?.payload.merchant == "Failed")
    }

    // MARK: In-flight entries are not re-offered too eagerly

    /// An entry claimed a moment ago is genuinely being worked on. Handing it
    /// to a second consumer straight away would double-apply it.
    @Test
    func aFreshClaimIsNotHandedOutTwice() {
        let (queue, _) = makeQueue()
        queue.enqueue(entry("Coffee"))

        #expect(queue.drain().count == 1)
        #expect(queue.drain().isEmpty, "an in-flight entry must not be re-claimed immediately")
    }

    // MARK: Enqueueing during a drain

    /// The widget can enqueue while the app is mid-apply. The new entry must
    /// survive the acknowledgement of the earlier batch.
    @Test
    func entriesAddedDuringADrainAreNotAcknowledgedAway() {
        let (queue, _) = makeQueue()
        queue.enqueue(entry("First"))

        let claimed = queue.drain()
        queue.enqueue(entry("ArrivedDuringApply"))
        queue.acknowledge(claimed.map(\.id))

        let remaining = queue.drain()
        #expect(remaining.count == 1)
        #expect(remaining.first?.payload.merchant == "ArrivedDuringApply")
    }

    // MARK: Duplicate suppression

    @Test
    func enqueueUnlessSuppressesAnEquivalentAction() {
        let (queue, _) = makeQueue()
        queue.enqueue(entry("Coffee")) { $0.merchant == "Coffee" }
        queue.enqueue(entry("Coffee")) { $0.merchant == "Coffee" }
        queue.enqueue(entry("Lunch")) { $0.merchant == "Lunch" }

        #expect(queue.count == 2, "the second identical action must not be queued")
    }

    @Test
    func enqueueUnlessStillAllowsDistinctActions() {
        let (queue, _) = makeQueue()
        queue.enqueue(entry("Coffee")) { $0.merchant == "Coffee" }
        queue.enqueue(entry("Lunch")) { $0.merchant == "Lunch" }
        #expect(queue.count == 2)
    }

    // MARK: Sign-out

    /// Pending actions must never be applied to the account that signs in
    /// next — including anything already handed to a consumer.
    @Test
    func clearRemovesQueuedAndInFlightEntries() {
        let (queue, _) = makeQueue()
        queue.enqueue(entry("Queued"))
        queue.enqueue(entry("InFlight"))
        _ = queue.drain()
        queue.enqueue(entry("AddedAfter"))

        queue.clear()
        #expect(queue.count == 0)
        #expect(queue.drain().isEmpty)
    }

    // MARK: Migration off UserDefaults

    /// An upgrade must not drop entries the previous implementation had
    /// already queued in the shared UserDefaults suite.
    @Test
    func legacyUserDefaultsEntriesAreMigratedOnce() throws {
        let suiteName = "swq-legacy-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyItems = [entry("OldCoffee"), entry("OldLunch")]
        defaults.set(try JSONEncoder().encode(legacyItems), forKey: "test_queue")

        let (queue, _) = makeQueue(legacy: defaults)
        let claimed = queue.drain()

        #expect(claimed.count == 2)
        #expect(claimed.map(\.payload.merchant).sorted() == ["OldCoffee", "OldLunch"])
        // The legacy blob is consumed, so a second pass cannot re-import it.
        #expect(defaults.data(forKey: "test_queue") == nil)
    }

    @Test
    func migrationDoesNotDiscardEntriesAlreadyInTheNewStore() throws {
        let suiteName = "swq-legacy-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(try JSONEncoder().encode([entry("Legacy")]), forKey: "test_queue")

        let (queue, _) = makeQueue(legacy: defaults)
        queue.enqueue(entry("New"))

        #expect(queue.count == 2)
    }

    // MARK: Payload fidelity

    /// Decimal amounts must survive the JSON round-trip exactly — a queue that
    /// rounds is a queue that loses money.
    @Test
    func decimalAmountsRoundTripExactly() {
        let (queue, _) = makeQueue()
        let awkward = Decimal(string: "12.345678")!
        queue.enqueue(QuickEntryPayload(amount: awkward, merchant: "Precision"))

        let claimed = queue.drain()
        #expect(claimed.first?.payload.amount == awkward)
    }

    @Test
    func queuesWithDifferentKeysDoNotInterfere() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swq-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let quick = SharedActionQueue<QuickEntryPayload>(
            key: "quick", directory: dir, legacyDefaults: nil
        )
        let bills = SharedActionQueue<QuickEntryPayload>(
            key: "bills", directory: dir, legacyDefaults: nil
        )
        quick.enqueue(entry("Coffee"))
        #expect(quick.count == 1)
        #expect(bills.count == 0)
    }
}
