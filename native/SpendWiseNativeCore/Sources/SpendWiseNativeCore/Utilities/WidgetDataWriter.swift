import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

public enum WidgetDataWriter {
    public static func writeSnapshot(
        expenses: [Expense],
        monthlyBudget: Decimal?,
        currencyCode: String,
        safeToSpendToday: Decimal? = nil,
        upcomingBills: [UpcomingBill] = [],
        weekBars: [Decimal]? = nil,
        momPercentChange: Double? = nil
    ) {
        let summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: currencyCode)
        let budgetSummary = BudgetSpendingCalculator.summarize(expenses)

        let topCategories = summary.categoryTotals
            .sorted { $0.value > $1.value }
            .prefix(3)
            .map { entry -> WidgetCategoryEntry in
                #if canImport(SwiftUI)
                let info = CategoryIcon.info(for: entry.key)
                return WidgetCategoryEntry(
                    name: entry.key,
                    amount: entry.value,
                    displayName: info.label,
                    icon: info.symbol,
                    colorHex: CategoryIcon.colorHex(for: entry.key)
                )
                #else
                return WidgetCategoryEntry(name: entry.key, amount: entry.value)
                #endif
            }

        let billEntries = upcomingBills.prefix(3).map { bill in
            WidgetBillEntry(
                ruleId: bill.recurringRuleId,
                name: bill.cleanedMerchantName,
                amount: bill.amount,
                currency: bill.currency,
                dueDateEpoch: bill.dueDate.timeIntervalSince1970,
                category: bill.category
            )
        }

        // Spend so far today.
        let calendar = Calendar.current
        let spentToday = expenses
            .filter { $0.type == .expense && calendar.isDateInToday($0.date) }
            .reduce(Decimal.zero) { $0 + $1.amount }

        // One-tap repeat purchases: (merchant, amount) pairs the user logs
        // again and again — 2+ occurrences this month, top 2 by frequency.
        var pairCounts: [String: (merchant: String, amount: Decimal, category: String, count: Int)] = [:]
        for expense in expenses where expense.type == .expense {
            let name = expense.cleanedMerchantName
            guard !name.isEmpty else { continue }
            let key = "\(name.lowercased())|\(expense.amount)"
            if var existing = pairCounts[key] {
                existing.count += 1
                pairCounts[key] = existing
            } else {
                pairCounts[key] = (name, expense.amount, expense.category, 1)
            }
        }
        let quickAdds = pairCounts.values
            .filter { $0.count >= 2 }
            .sorted { $0.count > $1.count }
            .prefix(2)
            .map { WidgetQuickAdd(merchant: $0.merchant, amount: $0.amount, category: $0.category) }

        let snapshot = WidgetSnapshotData(
            totalSpent: summary.totalSpent,
            totalIncome: summary.totalIncome,
            transactionCount: summary.transactionCount,
            budgetLimit: monthlyBudget,
            budgetSpent: budgetSummary.totalSpent,
            currencyCode: currencyCode,
            topCategories: topCategories,
            lastUpdated: Date(),
            safeToSpendToday: safeToSpendToday,
            upcomingBills: Array(billEntries),
            spentToday: spentToday,
            momPercentChange: momPercentChange,
            weekBars: weekBars,
            quickAdds: Array(quickAdds),
            pendingQueuedCount: 0  // app just synced; nothing pending
        )

        guard let defaults = UserDefaults(suiteName: WidgetSnapshotData.appGroupID),
              let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: WidgetSnapshotData.userDefaultsKey)

        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// Wipes everything SpendWise shares with the widget. Call on sign-out
    /// and account deletion so the widget never shows the previous user's
    /// finances, and queued widget actions can't leak into the next account.
    public static func clear() {
        if let defaults = UserDefaults(suiteName: WidgetSnapshotData.appGroupID) {
            defaults.removeObject(forKey: WidgetSnapshotData.userDefaultsKey)
            defaults.removeObject(forKey: SharedActionQueues.quickEntryKey)
            defaults.removeObject(forKey: SharedActionQueues.billActionKey)
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
