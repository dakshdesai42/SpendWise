import WidgetKit
import SwiftUI

struct SpendWiseWidgetEntry: TimelineEntry {
    let date: Date
    let totalSpent: Decimal
    let totalIncome: Decimal
    let transactionCount: Int
    let budgetLimit: Decimal?
    let budgetSpent: Decimal?
    let currencyCode: String
    let topCategories: [(name: String, amount: Decimal)]
    let isPlaceholder: Bool

    static let placeholder = SpendWiseWidgetEntry(
        date: Date(),
        totalSpent: 1250.00,
        totalIncome: 3500.00,
        transactionCount: 24,
        budgetLimit: 2000,
        budgetSpent: 1250.00,
        currencyCode: "USD",
        topCategories: [
            (name: "food", amount: 420),
            (name: "transport", amount: 310),
            (name: "entertainment", amount: 185)
        ],
        isPlaceholder: true
    )
}

struct SpendWiseWidgetProvider: TimelineProvider {
    private static let appGroupID = "group.com.spendwise42.app"
    private static let userDefaultsKey = "widget_snapshot"

    func placeholder(in context: Context) -> SpendWiseWidgetEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (SpendWiseWidgetEntry) -> Void) {
        completion(loadEntry() ?? .placeholder)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SpendWiseWidgetEntry>) -> Void) {
        let entry = loadEntry() ?? .placeholder
        let nextUpdate = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        let timeline = Timeline(entries: [entry], policy: .after(nextUpdate))
        completion(timeline)
    }

    private func loadEntry() -> SpendWiseWidgetEntry? {
        guard let defaults = UserDefaults(suiteName: Self.appGroupID),
              let data = defaults.data(forKey: Self.userDefaultsKey),
              let snapshot = try? JSONDecoder().decode(SnapshotDTO.self, from: data) else {
            return nil
        }

        return SpendWiseWidgetEntry(
            date: snapshot.lastUpdated,
            totalSpent: snapshot.totalSpent,
            totalIncome: snapshot.totalIncome,
            transactionCount: snapshot.transactionCount,
            budgetLimit: snapshot.budgetLimit,
            budgetSpent: snapshot.budgetSpent,
            currencyCode: snapshot.currencyCode,
            topCategories: snapshot.topCategories.map { ($0.name, $0.amount) },
            isPlaceholder: false
        )
    }
}

// Lightweight DTO so the widget doesn't depend on SpendWiseNativeCore
private struct SnapshotDTO: Codable {
    var totalSpent: Decimal
    var totalIncome: Decimal
    var transactionCount: Int
    var budgetLimit: Decimal?
    var budgetSpent: Decimal?
    var currencyCode: String
    var topCategories: [CategoryEntry]
    var lastUpdated: Date

    struct CategoryEntry: Codable {
        var name: String
        var amount: Decimal
    }
}
