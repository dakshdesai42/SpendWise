import Foundation

public enum MerchantIntelligenceCalculator {
    /// Ranks top merchants by total spend, frequency, and trend vs previous month.
    public static func calculate(
        currentExpenses: [Expense],
        previousExpenses: [Expense],
        limit: Int = 5
    ) -> [MerchantInsight] {
        let currentByMerchant = groupByMerchant(currentExpenses)
        let previousByMerchant = groupByMerchant(previousExpenses)

        var insights: [MerchantInsight] = []

        for (merchant, expenses) in currentByMerchant {
            let totalSpent = expenses.reduce(Decimal.zero) { $0 + $1.amount }
            let count = expenses.count
            let average = count > 0 ? totalSpent / Decimal(count) : .zero

            let previousTotal: Decimal? = previousByMerchant[merchant].map { group in
                group.reduce(Decimal.zero) { $0 + $1.amount }
            }

            let trend: MerchantInsight.Trend
            if let prev = previousTotal {
                if prev == .zero {
                    trend = .new
                } else {
                    let delta = totalSpent - prev
                    let threshold = prev * Decimal(string: "0.05")!
                    if delta > threshold {
                        trend = .up
                    } else if delta < -threshold {
                        trend = .down
                    } else {
                        trend = .flat
                    }
                }
            } else {
                trend = .new
            }

            // Find the most common category for this merchant
            var categoryCounts: [String: Int] = [:]
            for expense in expenses {
                categoryCounts[expense.category, default: 0] += 1
            }
            let topCategory = categoryCounts.max(by: { $0.value < $1.value })?.key ?? "other"

            insights.append(MerchantInsight(
                merchant: merchant,
                totalSpent: totalSpent,
                transactionCount: count,
                averageAmount: average,
                trend: trend,
                previousMonthSpent: previousTotal,
                topCategory: topCategory
            ))
        }

        return insights
            .sorted { $0.totalSpent > $1.totalSpent }
            .prefix(limit)
            .map { $0 }
    }

    private static func groupByMerchant(_ expenses: [Expense]) -> [String: [Expense]] {
        var groups: [String: [Expense]] = [:]
        for expense in expenses where expense.type == .expense {
            let name = expense.cleanedMerchantName
            groups[name, default: []].append(expense)
        }
        return groups
    }
}
