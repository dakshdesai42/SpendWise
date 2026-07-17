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

public final class SharedActionQueue<Payload: Codable>: @unchecked Sendable {
    public static var appGroupID: String { WidgetSnapshotData.appGroupID }

    private let key: String
    private let defaults: UserDefaults?
    private let queue = DispatchQueue(label: "SharedActionQueue")

    public init(key: String, defaults: UserDefaults? = UserDefaults(suiteName: SharedActionQueue.appGroupID)) {
        self.key = key
        self.defaults = defaults
    }

    public func enqueue(_ payload: Payload) {
        queue.sync {
            var items = readAll()
            items.append(payload)
            write(items)
        }
    }

    public func drain() -> [Payload] {
        queue.sync {
            let items = readAll()
            defaults?.removeObject(forKey: key)
            return items
        }
    }

    public var count: Int {
        queue.sync { readAll().count }
    }

    private func readAll() -> [Payload] {
        guard let data = defaults?.data(forKey: key),
              let items = try? JSONDecoder().decode([Payload].self, from: data) else {
            return []
        }
        return items
    }

    private func write(_ items: [Payload]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults?.set(data, forKey: key)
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
