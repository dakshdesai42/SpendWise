#if canImport(SwiftUI)
import SwiftUI

// MARK: - Dashboard rows
//
// The three row builders from `NativeDashboardView`, promoted from
// `@ViewBuilder private func` to real `View` types.
//
// WHY THIS IS WORTH DOING. `NativeDashboardView` is one struct, 2,100+ lines,
// with 39 computed sub-views. SwiftUI tracks dependencies PER VIEW TYPE, so
// any change to anything the dashboard observes re-evaluates that struct's
// body and every builder reachable from it — including every row of every
// `ForEach`. As separate types, each row's body re-runs only when the value
// it was handed actually changes, and `Equatable` lets SwiftUI skip the
// comparison work entirely for untouched rows.
//
// These three were extracted first because they were already pure functions
// of their arguments: none of them read the view model or any `@State`. Rows
// inside a `ForEach` are also where the win is largest — they are the views
// that exist in quantity.

struct DashboardGoalRow: View {
    let goal: SavingsGoal
    let currencyCode: String

    private var progressColor: Color {
        if goal.progress >= 0.75 { return SpendWiseColors.accentGreen }
        if goal.progress >= 0.4 { return SpendWiseColors.accentBlue }
        return SpendWiseColors.accentOrange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            HStack(spacing: SpendWiseSpacing.sm) {
                Image(systemName: goal.icon)
                    .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                    .foregroundStyle(progressColor)
                Text(goal.name)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text("\(Int(goal.progress * 100))%")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(progressColor)
            }

            BudgetProgressBar(progress: goal.progress, height: 6, tint: progressColor)

            HStack {
                Text("\(CurrencyFormatter.format(goal.currentSaved, currencyCode: currencyCode)) saved")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                Spacer()
                Text("of \(CurrencyFormatter.format(goal.targetAmount, currencyCode: currencyCode))")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            if let deadline = goal.deadline {
                let daysLeft = Calendar.current.dateComponents([.day], from: Date(), to: deadline).day ?? 0
                HStack(spacing: SpendWiseSpacing.sm) {
                    if daysLeft > 0 {
                        Text("\(daysLeft) days remaining")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(daysLeft < 30 ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                    }
                    if let perDay = goal.requiredPerDay {
                        Text("·")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        Text("\(CurrencyFormatter.format(perDay, currencyCode: currencyCode))/day")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.accentOrange)
                    }
                }
            }
        }
    }
}

struct DashboardMerchantRow: View {
    let merchant: MerchantInsight
    let currencyCode: String

    private var trendColor: Color {
        switch merchant.trend {
        case .up: SpendWiseColors.accentOrange
        case .down: SpendWiseColors.accentGreen
        case .flat: SpendWiseColors.textTertiary
        case .new: SpendWiseColors.accentBlue
        }
    }

    private var trendIcon: String {
        switch merchant.trend {
        case .up: "arrow.up.right"
        case .down: "arrow.down.right"
        case .flat: "minus"
        case .new: "sparkles"
        }
    }

    var body: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            MerchantLogoView(merchant: merchant.merchant, category: merchant.topCategory, size: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(merchant.merchant)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text("\(merchant.transactionCount) txn\(merchant.transactionCount == 1 ? "" : "s")")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    Text("·")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    Text("avg \(CurrencyFormatter.format(merchant.averageAmount, currencyCode: currencyCode))")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(CurrencyFormatter.format(merchant.totalSpent, currencyCode: currencyCode))
                    .font(SpendWiseFont.amount)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                HStack(spacing: 2) {
                    Image(systemName: trendIcon)
                        .font(.caption2.weight(.bold))
                    if let pct = merchant.percentChange {
                        Text("\(Int(abs(pct).rounded()))%")
                            .font(SpendWiseFont.caption)
                    } else {
                        Text("New")
                            .font(SpendWiseFont.caption)
                    }
                }
                .foregroundStyle(trendColor)
            }
        }
    }
}

struct DashboardRecentExpenseRow: View {
    let expense: Expense

    var body: some View {
        let isToday = Calendar.current.isDateInToday(expense.date)
        let amount = CurrencyFormatter.format(expense.amount, currencyCode: expense.currency)

        HStack(spacing: SpendWiseSpacing.md) {
            MerchantLogoView(merchant: expense.cleanedMerchantName, category: expense.category, size: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(expense.cleanedMerchantName)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                // Today's diary already says "Today" in the header — repeat
                // the category, not the date, on every row.
                Text(isToday
                     ? CategoryIcon.info(for: CategoryResolver.key(for: expense)).label
                     : expense.date.formatted(date: .abbreviated, time: .omitted))
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer()

            Text(amount)
                .font(SpendWiseFont.amount)
                .foregroundStyle(SpendWiseColors.textPrimary)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(expense.cleanedMerchantName), \(amount)")
    }
}
#endif
