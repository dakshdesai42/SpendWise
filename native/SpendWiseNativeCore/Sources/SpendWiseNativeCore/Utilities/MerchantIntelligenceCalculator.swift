import Foundation

public enum MerchantIntelligenceCalculator {
    /// Threshold (5%) used to classify trend direction. Hoisted to avoid re-parsing per merchant.
    private static let trendThresholdFactor = Decimal(string: "0.05")!

    /// Ranks top merchants by total spend, frequency, and trend vs previous month.
    public static func calculate(
        currentExpenses: [Expense],
        previousExpenses: [Expense],
        limit: Int = 5
    ) -> [MerchantInsight] {
        let currentByMerchant = groupByMerchant(currentExpenses)
        let previousTotals = previousTotalsByMerchant(previousExpenses)

        var insights: [MerchantInsight] = []
        insights.reserveCapacity(currentByMerchant.count)

        for (merchant, expenses) in currentByMerchant {
            // Single pass: totals, counts, and category histogram in one traversal.
            var totalSpent: Decimal = .zero
            var categoryCounts: [String: Int] = [:]
            var topCategory = "other"
            var topCategoryCount = 0
            for expense in expenses {
                totalSpent += expense.amount
                let next = categoryCounts[expense.category, default: 0] + 1
                categoryCounts[expense.category] = next
                if next > topCategoryCount {
                    topCategoryCount = next
                    topCategory = expense.category
                }
            }
            let count = expenses.count
            let average = count > 0 ? totalSpent / Decimal(count) : .zero

            let previousTotal = previousTotals[merchant]

            let trend: MerchantInsight.Trend
            if let prev = previousTotal {
                if prev == .zero {
                    trend = .new
                } else {
                    let delta = totalSpent - prev
                    let threshold = prev * Self.trendThresholdFactor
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

    /// Previous-month total-by-merchant, avoiding the intermediate `[String: [Expense]]` map
    /// plus a second `.reduce` pass. Materially faster when previous month is large.
    private static func previousTotalsByMerchant(_ expenses: [Expense]) -> [String: Decimal] {
        var totals: [String: Decimal] = [:]
        for expense in expenses where expense.type == .expense {
            totals[expense.cleanedMerchantName, default: .zero] += expense.amount
        }
        return totals
    }
}
