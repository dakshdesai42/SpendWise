import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

public enum WidgetDataWriter {
    public static func writeSnapshot(
        expenses: [Expense],
        monthlyBudget: Decimal?,
        currencyCode: String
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

        let snapshot = WidgetSnapshotData(
            totalSpent: summary.totalSpent,
            totalIncome: summary.totalIncome,
            transactionCount: summary.transactionCount,
            budgetLimit: monthlyBudget,
            budgetSpent: budgetSummary.totalSpent,
            currencyCode: currencyCode,
            topCategories: topCategories,
            lastUpdated: Date()
        )

        guard let defaults = UserDefaults(suiteName: WidgetSnapshotData.appGroupID),
              let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: WidgetSnapshotData.userDefaultsKey)

        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
