import Foundation
import Testing
@testable import SpendWiseNativeCore

struct SharedActionQueuesTests {
    private func makeQueue<P: Codable>(_ type: P.Type) -> SharedActionQueue<P> {
        // Isolated suite per test run so tests never touch real app state.
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return SharedActionQueue<P>(key: "test_queue", defaults: defaults)
    }

    @Test
    func enqueueAndDrainRoundTripsPayloads() {
        let queue = makeQueue(QuickEntryPayload.self)
        let payload = QuickEntryPayload(amount: 12.5, merchant: "Starbucks", categoryKey: "food")

        queue.enqueue(payload)
        #expect(queue.count == 1)

        let drained = queue.drain()
        #expect(drained == [payload])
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
        #expect(drained.map(\.merchant) == ["A", "B"])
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
