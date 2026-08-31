import Foundation
import Testing
@testable import SpendWiseNativeCore

struct SharedActionQueuesTests {
    private func makeQueue<P: Codable>(_ type: P.Type) -> SharedActionQueue<P> {
        // Isolated directory per test run so tests never touch real app state.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sq-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return SharedActionQueue<P>(key: "test_queue", directory: dir, legacyDefaults: nil)
    }

    @Test
    func enqueueAndDrainRoundTripsPayloads() {
        let queue = makeQueue(QuickEntryPayload.self)
        let payload = QuickEntryPayload(amount: 12.5, merchant: "Starbucks", categoryKey: "food")

        queue.enqueue(payload)
        #expect(queue.count == 1)

        let drained = queue.drain()
        #expect(drained.map(\.payload) == [payload])

        // Draining no longer destroys: the entry is HELD until acknowledged,
        // which is what makes a crash mid-apply recoverable.
        #expect(queue.count == 1)
        queue.acknowledge(drained.map(\.id))
        #expect(queue.count == 0)
        #expect(queue.drain().isEmpty)
    }

    @Test
    func preservesFIFOOrder() {
        let queue = makeQueue(QuickEntryPayload.self)
        let first = QuickEntryPayload(amount: 1, merchant: "A")
        let second = QuickEntryPayload(amount: 2, merchant: "B")

        queue.enqueue(first)
        queue.enqueue(second)

        let drained = queue.drain()
        #expect(drained.map(\.payload.merchant) == ["A", "B"])
    }

    @Test
    func quickEntryDraftMapsFields() {
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        let payload = QuickEntryPayload(
            amount: 42,
            merchant: "Uber",
            categoryKey: "transport",
            type: .expense,
            note: "airport",
            date: date
        )
        let draft = payload.draft()

        #expect(draft.amount == 42)
        #expect(draft.merchant == "Uber")
        #expect(draft.category == "transport")
        #expect(draft.type == .expense)
        #expect(draft.note == "airport")
        #expect(draft.date == date)
        // Currency intentionally left empty for the host to fill.
        #expect(draft.currency.isEmpty)
        // The payload's identity must reach the draft — it becomes the
        // Firestore document id, which is what makes a re-applied entry
        // overwrite rather than duplicate.
        #expect(draft.idempotencyKey == payload.id)
    }

    // MARK: Idempotency of re-applied queue entries

    /// The queue is at-least-once: an entry saved but not yet acknowledged is
    /// re-offered after a crash. That is only safe because the draft carries a
    /// STABLE key — the same payload must always produce the same key, so the
    /// second save overwrites the first document instead of creating a twin.
    @Test
    func theSamePayloadAlwaysYieldsTheSameIdempotencyKey() {
        let payload = QuickEntryPayload(amount: 9.99, merchant: "Pret")
        #expect(payload.draft().idempotencyKey == payload.draft().idempotencyKey)
        #expect(payload.draft().idempotencyKey == payload.id)
    }

    @Test
    func distinctPayloadsYieldDistinctIdempotencyKeys() {
        // Two genuinely separate purchases that happen to match in every
        // visible field must NOT collapse into one document.
        let first = QuickEntryPayload(amount: 3, merchant: "Coffee")
        let second = QuickEntryPayload(amount: 3, merchant: "Coffee")
        #expect(first.id != second.id)
        #expect(first.draft().idempotencyKey != second.draft().idempotencyKey)
    }

    /// An entry that survives a drain/release cycle keeps its identity, so a
    /// retry after an offline failure still targets the same document.
    @Test
    func identitySurvivesAReleasedRetry() {
        let queue = makeQueue(QuickEntryPayload.self)
        let payload = QuickEntryPayload(amount: 20, merchant: "Boots")
        queue.enqueue(payload)

        let first = queue.drain()
        queue.release(first.map(\.id))
        let second = queue.drain()

        #expect(second.first?.payload.id == payload.id)
        #expect(second.first?.payload.draft().idempotencyKey == payload.id)
    }

    /// Drafts composed inside the app carry no key and must each get a fresh
    /// document id — otherwise two identical manual entries would overwrite
    /// one another.
    @Test
    func inAppDraftsCarryNoIdempotencyKey() {
        let draft = ExpenseDraft(
            amount: 10, category: "food", note: "", date: Date(), currency: "GBP"
        )
        #expect(draft.idempotencyKey == nil)
    }

    @Test
    func quickEntryWithoutCategoryFallsBackToOther() {
        let draft = QuickEntryPayload(amount: 5, merchant: "Somewhere").draft()
        #expect(draft.category == "other")
    }

    @Test
    func billActionPayloadRoundTripsThroughJSON() throws {
        // The host app and widget extension both use SpendWiseShared; this
        // test pins the app-group queue wire format so it cannot drift.
        let action = WidgetBillActionPayload(
            ruleId: "rule1",
            dueDateEpoch: 1_750_000_000,
            amount: 15.49,
            currency: "USD",
            name: "Netflix",
            category: "subscription"
        )
        let data = try JSONEncoder().encode([action])
        let decoded = try JSONDecoder().decode([WidgetBillActionPayload].self, from: data)

        #expect(decoded == [action])
        #expect(decoded[0].dueDate == Date(timeIntervalSince1970: 1_750_000_000))
    }

    @Test
    func widgetSnapshotDecodesWithoutNewOptionalFields() throws {
        // Snapshots written by older builds lack safeToSpendToday/upcomingBills.
        let legacyJSON = """
        {"totalSpent": 100, "totalIncome": 200, "transactionCount": 3,
         "currencyCode": "USD", "topCategories": [], "lastUpdated": 700000000}
        """.data(using: .utf8)!

        let snapshot = try JSONDecoder().decode(WidgetSnapshotData.self, from: legacyJSON)
        #expect(snapshot.safeToSpendToday == nil)
        #expect(snapshot.upcomingBills == nil)
    }
}
