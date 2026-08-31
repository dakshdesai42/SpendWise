import AppIntents
import Foundation
import WidgetKit
import SpendWiseShared

// MARK: - Widget configuration (focus)
//
// One widget, one job — the user picks that job when adding it. Rather than
// shipping four half-widgets in miniature, the same tile focuses on Today,
// Budget, Bills, or a full Overview based on this configuration.

enum WidgetFocus: String, AppEnum {
    case overview
    case today
    case budget
    case bills

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Focus" }

    static var caseDisplayRepresentations: [WidgetFocus: DisplayRepresentation] {
        [
            .overview: DisplayRepresentation(title: "Overview", subtitle: "Everything at a glance"),
            .today: DisplayRepresentation(title: "Today", subtitle: "Safe-to-spend + quick add"),
            .budget: DisplayRepresentation(title: "Budget", subtitle: "Pace + top categories"),
            .bills: DisplayRepresentation(title: "Bills", subtitle: "What's due, mark paid")
        ]
    }
}

struct SpendWiseWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "SpendWise Widget"
    static var description = IntentDescription("Choose what this widget focuses on.")

    @Parameter(title: "Focus", default: .overview)
    var focus: WidgetFocus

    init() {}

    init(focus: WidgetFocus) {
        self.focus = focus
    }
}

// MARK: - Widget App Intents
//
// Intents run inside the widget extension, so they cannot touch Firebase or app
// state directly. They enqueue shared SpendWise payloads into the App Group;
// the main app drains those queues on activation using the same path as Siri.

struct WidgetQuickLogIntent: AppIntent {
    static let title: LocalizedStringResource = "Quick Log Purchase"
    static let description = IntentDescription("Logs a repeat purchase to SpendWise.")
    static let openAppWhenRun = false

    @Parameter(title: "Merchant")
    var merchant: String

    @Parameter(title: "Amount")
    var amount: Double

    @Parameter(title: "Category")
    var category: String

    init() {}

    init(merchant: String, amount: Decimal, category: String) {
        self.merchant = merchant
        self.amount = NSDecimalNumber(decimal: amount).doubleValue
        self.category = category
    }

    func perform() async throws -> some IntentResult {
        WidgetSharedStore.enqueueQuickEntry(merchant: merchant, amount: amount, category: category)
        WidgetSharedStore.incrementPendingQueuedCount()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// One-tap log of the user's top preset, with no parameters — used by the
/// Control Center / Lock Screen control where there's no room to choose.
struct LogTopQuickAddIntent: AppIntent {
    static let title: LocalizedStringResource = "Quick Add Expense"
    static let description = IntentDescription("Logs your most frequent purchase to SpendWise.")
    static let openAppWhenRun = false

    init() {}

    func perform() async throws -> some IntentResult {
        if let top = WidgetSharedStore.topQuickAdd() {
            WidgetSharedStore.enqueueQuickEntry(
                merchant: top.merchant,
                amount: NSDecimalNumber(decimal: top.amount).doubleValue,
                category: top.category
            )
            WidgetSharedStore.incrementPendingQueuedCount()
            WidgetCenter.shared.reloadAllTimelines()
        }
        return .result()
    }
}

struct MarkBillPaidIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Bill Paid"
    static let description = IntentDescription("Marks an upcoming bill as paid in SpendWise.")
    static let openAppWhenRun = false

    @Parameter(title: "Rule ID")
    var ruleId: String

    @Parameter(title: "Due Date (epoch)")
    var dueDateEpoch: Double

    init() {}

    init(ruleId: String, dueDateEpoch: Double) {
        self.ruleId = ruleId
        self.dueDateEpoch = dueDateEpoch
    }

    func perform() async throws -> some IntentResult {
        WidgetSharedStore.enqueueBillAction(ruleId: ruleId, dueDateEpoch: dueDateEpoch)
        WidgetSharedStore.removeBillFromSnapshot(ruleId: ruleId, dueDateEpoch: dueDateEpoch)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

// MARK: - Shared App Group Storage Helpers

enum WidgetSharedStore {
    static func loadSnapshot() -> WidgetSnapshotData? {
        WidgetSnapshotData.load()
    }

    static func enqueueQuickEntry(merchant: String, amount: Double, category: String) {
        let cleanedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedMerchant.isEmpty, amount > 0, amount.isFinite else { return }

        let payload = QuickEntryPayload(
            amount: Decimal(amount),
            merchant: cleanedMerchant,
            categoryKey: category.isEmpty ? nil : category,
            typeRawValue: "expense",
            note: "",
            date: Date()
        )
        SharedActionQueues.quickEntries().enqueue(payload)
    }

    static func topQuickAdd() -> WidgetQuickAddItem? {
        guard let first = loadSnapshot()?.quickAdds?.first else { return nil }
        return WidgetQuickAddItem(merchant: first.merchant, amount: first.amount, category: first.category)
    }

    /// Optimistic feedback: bump the "queued" badge until the app drains.
    static func incrementPendingQueuedCount() {
        guard var snapshot = loadSnapshot() else { return }
        snapshot.pendingQueuedCount = (snapshot.pendingQueuedCount ?? 0) + 1
        saveSnapshot(snapshot)
    }

    static func enqueueBillAction(ruleId: String, dueDateEpoch: Double) {
        let bill = loadSnapshot()?.upcomingBills?.first {
            $0.ruleId == ruleId && abs($0.dueDateEpoch - dueDateEpoch) < 1
        }

        let action = WidgetBillActionPayload(
            ruleId: ruleId,
            dueDateEpoch: dueDateEpoch,
            amount: bill?.amount ?? 0,
            currency: bill?.currency ?? "USD",
            name: bill?.name ?? "Bill",
            category: bill?.category ?? "other"
        )

        // Go through the queue rather than hand-rolling a UserDefaults
        // read-modify-write here. This ran in the WIDGET process while the app
        // could be draining in its own, with nothing serialising the two: the
        // decode-check-append-encode cycle could interleave and lose an
        // action, or let two rapid taps both observe an empty queue and both
        // append. `enqueue(_:unless:)` performs the duplicate test and the
        // append inside one cross-process file-coordination barrier.
        SharedActionQueues.billActions().enqueue(action) { existing in
            existing.ruleId == ruleId && abs(existing.dueDateEpoch - dueDateEpoch) < 1
        }
    }

    /// Optimistic UI: drop the bill from the snapshot so the widget updates
    /// immediately; the app rewrites the snapshot with truth on next open.
    static func removeBillFromSnapshot(ruleId: String, dueDateEpoch: Double) {
        guard var snapshot = loadSnapshot() else { return }
        snapshot.upcomingBills?.removeAll {
            $0.ruleId == ruleId && abs($0.dueDateEpoch - dueDateEpoch) < 1
        }
        saveSnapshot(snapshot)
    }

    private static func saveSnapshot(_ snapshot: WidgetSnapshotData) {
        guard let defaults = UserDefaults(suiteName: WidgetSnapshotData.appGroupID),
              let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: WidgetSnapshotData.userDefaultsKey)
    }
}
