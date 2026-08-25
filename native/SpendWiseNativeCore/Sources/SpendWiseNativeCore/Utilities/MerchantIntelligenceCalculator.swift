import Foundation

public enum MerchantIntelligenceCalculator {
    /// Threshold (5%) used to classify trend direction. Hoisted to avoid re-parsing per merchant.
    private static let trendThresholdFactor = Decimal(string: "0.05")!

    /// Ranks top merchants by total spend, frequency, and trend vs previous month.
    public static func calculate(
        currentExpenses: [Expense],
        previousExpenses: [Expense],
        homeCurrency: String = "USD",
        limit: Int = 5
    ) -> [MerchantInsight] {
        let currentByMerchant = groupByMerchantIdentity(currentExpenses)
        let previousTotals = previousTotalsByMerchant(previousExpenses, homeCurrency: homeCurrency)

        var insights: [MerchantInsight] = []
        insights.reserveCapacity(currentByMerchant.count)

        for (merchantId, group) in currentByMerchant {
            let expenses = group.expenses
            // Single pass: totals, counts, and category histogram in one traversal.
            var totalSpent: Decimal = .zero
            var categoryCounts: [String: Int] = [:]
            var topCategory = "other"
            var topCategoryCount = 0
            for expense in expenses {
                guard let amount = ExpenseSummaryCalculator.spendingContribution(
                    expense,
                    homeCurrency: homeCurrency
                ) else { continue }
                totalSpent += amount
                let next = categoryCounts[expense.category, default: 0] + 1
                categoryCounts[expense.category] = next
                if next > topCategoryCount {
                    topCategoryCount = next
                    topCategory = expense.category
                }
            }
            let count = categoryCounts.values.reduce(0, +)
            guard count > 0 else { continue }
            let average = count > 0 ? totalSpent / Decimal(count) : .zero

            let previousTotal = previousTotals[merchantId]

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
                merchant: group.displayName,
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

    private struct MerchantGroup {
        var displayName: String
        var expenses: [Expense]
    }

    private static func groupByMerchantIdentity(_ expenses: [Expense]) -> [String: MerchantGroup] {
        var groups: [String: MerchantGroup] = [:]
        for expense in expenses where expense.type == .expense {
            let identity = MerchantIdentityResolver.identity(for: expense)
            var group = groups[identity.id] ?? MerchantGroup(displayName: identity.displayName, expenses: [])
            group.expenses.append(expense)
            groups[identity.id] = group
        }
        return groups
    }

    /// Previous-month total-by-merchant, avoiding the intermediate `[String: [Expense]]` map
    /// plus a second `.reduce` pass. Materially faster when previous month is large.
    private static func previousTotalsByMerchant(
        _ expenses: [Expense],
        homeCurrency: String
    ) -> [String: Decimal] {
        var totals: [String: Decimal] = [:]
        for expense in expenses where expense.type == .expense {
            guard let amount = ExpenseSummaryCalculator.spendingContribution(
                expense,
                homeCurrency: homeCurrency
            ) else { continue }
            totals[MerchantIdentityResolver.identity(for: expense).id, default: .zero] += amount
        }
        return totals
    }
}
