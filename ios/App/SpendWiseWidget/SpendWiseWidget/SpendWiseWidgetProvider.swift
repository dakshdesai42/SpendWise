import WidgetKit
import SwiftUI

/// Widget-local category item carrying pre-resolved display metadata from the host app.
struct WidgetCategoryItem: Equatable {
    let name: String
    let amount: Decimal
    let displayName: String?
    let icon: String?
    let colorHex: String?
}

struct SpendWiseWidgetEntry: TimelineEntry {
    let date: Date
    let totalSpent: Decimal
    let totalIncome: Decimal
    let transactionCount: Int
    let budgetLimit: Decimal?
    let budgetSpent: Decimal?
    let currencyCode: String
    let topCategories: [WidgetCategoryItem]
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
            WidgetCategoryItem(name: "food", amount: 420, displayName: "Food", icon: "fork.knife", colorHex: nil),
            WidgetCategoryItem(name: "transport", amount: 310, displayName: "Transport", icon: "car.fill", colorHex: nil),
            WidgetCategoryItem(name: "entertainment", amount: 185, displayName: "Entertainment", icon: "film.fill", colorHex: nil)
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
            topCategories: snapshot.topCategories.map {
                WidgetCategoryItem(
                    name: $0.name,
                    amount: $0.amount,
                    displayName: $0.displayName,
                    icon: $0.icon,
                    colorHex: $0.colorHex
                )
            },
            isPlaceholder: false
        )
    }
}

// Lightweight DTO so the widget doesn't depend on SpendWiseNativeCore.
// Field names must match WidgetSnapshotData/WidgetCategoryEntry in the native core.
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
        var displayName: String?
        var icon: String?
        var colorHex: String?
    }
}
