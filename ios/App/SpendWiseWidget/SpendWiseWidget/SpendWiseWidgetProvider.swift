import WidgetKit
import SwiftUI
import SpendWiseShared

/// Widget-local category item carrying pre-resolved display metadata from the host app.
struct WidgetCategoryItem: Identifiable, Equatable {
    let name: String
    let amount: Decimal
    let displayName: String?
    let icon: String?
    let colorHex: String?

    var id: String { name }
}

struct WidgetBill: Identifiable, Equatable {
    let ruleId: String
    let name: String
    let amount: Decimal
    let currency: String
    let dueDate: Date
    let dueDateEpoch: TimeInterval
    let category: String

    var id: String { "\(ruleId)-\(Int(dueDateEpoch))" }
}

/// One-tap repeat purchase ("Chai ₹20"), mined by the host from frequent
/// (merchant, amount) pairs and surfaced as an interactive widget button.
struct WidgetQuickAddItem: Identifiable, Equatable {
    let merchant: String
    let amount: Decimal
    let category: String

    var id: String { "\(merchant)-\(amount)" }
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
    let safeToSpendToday: Decimal?
    let upcomingBills: [WidgetBill]
    let spentToday: Decimal?
    let momPercentChange: Double?
    let weekBars: [Decimal]
    let quickAdds: [WidgetQuickAddItem]
    let pendingQueuedCount: Int
    let isPlaceholder: Bool

    /// Smart Stack relevance: surface SpendWise when money needs attention —
    /// a bill due within a day, or the budget nearly gone.
    var relevance: TimelineEntryRelevance? {
        var score: Float = 20
        let calendar = Calendar.current
        if upcomingBills.contains(where: {
            calendar.isDateInToday($0.dueDate) || calendar.isDateInTomorrow($0.dueDate)
        }) {
            score = max(score, 75)
        }
        if let limit = budgetLimit, limit > 0 {
            let progress = NSDecimalNumber(decimal: (budgetSpent ?? totalSpent) / limit).doubleValue
            if progress >= 1.0 {
                score = max(score, 85)
            } else if progress >= 0.9 {
                score = max(score, 60)
            }
        }
        return TimelineEntryRelevance(score: score)
    }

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
        safeToSpendToday: 38,
        upcomingBills: [
            WidgetBill(
                ruleId: "placeholder",
                name: "Netflix",
                amount: 15.49,
                currency: "USD",
                dueDate: Date().addingTimeInterval(86_400),
                dueDateEpoch: Date().addingTimeInterval(86_400).timeIntervalSince1970,
                category: "subscription"
            )
        ],
        spentToday: 24,
        momPercentChange: -12,
        weekBars: [42, 18, 0, 65, 30, 12, 24],
        quickAdds: [
            WidgetQuickAddItem(merchant: "Chai Point", amount: 20, category: "food"),
            WidgetQuickAddItem(merchant: "Metro", amount: 60, category: "transport")
        ],
        pendingQueuedCount: 0,
        isPlaceholder: true
    )
}

struct SpendWiseWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> SpendWiseWidgetEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (SpendWiseWidgetEntry) -> Void) {
        completion(loadEntry() ?? .placeholder)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SpendWiseWidgetEntry>) -> Void) {
        let now = Date()
        let calendar = Calendar.current
        let entry = loadEntry() ?? .placeholder

        // Two entries: now, and one at the next midnight with the day-scoped
        // numbers rolled over — so "safe today" and the week strip never show
        // yesterday after the date changes, even if WidgetKit throttles the
        // hourly reload.
        var entries = [entry]
        if !entry.isPlaceholder,
           let midnight = calendar.nextDate(
               after: now,
               matching: DateComponents(hour: 0, minute: 0, second: 5),
               matchingPolicy: .nextTime
           ) {
            entries.append(Self.rolledOverEntry(from: entry, at: midnight, calendar: calendar))
        }

        let nextUpdate = calendar.date(byAdding: .hour, value: 1, to: now) ?? now
        completion(Timeline(entries: entries, policy: .after(nextUpdate)))
    }

    /// The entry as it should look just after midnight: nothing spent today
    /// yet, the week strip shifted by a day, and safe-to-spend recomputed
    /// from the remaining budget spread over the remaining days of the month.
    static func rolledOverEntry(
        from entry: SpendWiseWidgetEntry,
        at midnight: Date,
        calendar: Calendar
    ) -> SpendWiseWidgetEntry {
        var newSafeToSpend: Decimal? = entry.safeToSpendToday
        if let limit = entry.budgetLimit, limit > 0 {
            let spent = entry.budgetSpent ?? entry.totalSpent
            let remaining = max(0, limit - spent)
            let dayOfMonth = calendar.component(.day, from: midnight)
            let daysInMonth = calendar.range(of: .day, in: .month, for: midnight)?.count ?? 30
            let daysLeft = max(1, daysInMonth - dayOfMonth + 1)
            var rounded = Decimal()
            var raw = remaining / Decimal(daysLeft)
            NSDecimalRound(&rounded, &raw, 0, .down)
            newSafeToSpend = rounded
        }

        let shiftedBars: [Decimal] = entry.weekBars.isEmpty
            ? []
            : Array(entry.weekBars.dropFirst()) + [0]

        return SpendWiseWidgetEntry(
            date: midnight,
            totalSpent: entry.totalSpent,
            totalIncome: entry.totalIncome,
            transactionCount: entry.transactionCount,
            budgetLimit: entry.budgetLimit,
            budgetSpent: entry.budgetSpent,
            currencyCode: entry.currencyCode,
            topCategories: entry.topCategories,
            safeToSpendToday: newSafeToSpend,
            upcomingBills: entry.upcomingBills,
            spentToday: 0,
            momPercentChange: entry.momPercentChange,
            weekBars: shiftedBars,
            quickAdds: entry.quickAdds,
            pendingQueuedCount: entry.pendingQueuedCount,
            isPlaceholder: false
        )
    }

    private func loadEntry() -> SpendWiseWidgetEntry? {
        guard let snapshot = WidgetSnapshotData.load() else { return nil }

        let bills = (snapshot.upcomingBills ?? []).map { bill in
            WidgetBill(
                ruleId: bill.ruleId,
                name: bill.name,
                amount: bill.amount,
                currency: bill.currency,
                dueDate: Date(timeIntervalSince1970: bill.dueDateEpoch),
                dueDateEpoch: bill.dueDateEpoch,
                category: bill.category
            )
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
            safeToSpendToday: snapshot.safeToSpendToday,
            upcomingBills: bills,
            spentToday: snapshot.spentToday,
            momPercentChange: snapshot.momPercentChange,
            weekBars: snapshot.weekBars ?? [],
            quickAdds: (snapshot.quickAdds ?? []).map {
                WidgetQuickAddItem(merchant: $0.merchant, amount: $0.amount, category: $0.category)
            },
            pendingQueuedCount: snapshot.pendingQueuedCount ?? 0,
            isPlaceholder: false
        )
    }
}
