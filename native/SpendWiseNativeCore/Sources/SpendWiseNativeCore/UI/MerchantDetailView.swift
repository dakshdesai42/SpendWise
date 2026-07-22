#if canImport(SwiftUI)
import SwiftUI

// MARK: - MerchantDetailView
//
// Everything about one merchant: 6-month total, average per visit, monthly
// trend bars, recurring status, and the full transaction list. Reached by
// tapping a merchant on the Dashboard's Top Merchants or via the context
// menu on Activity rows.
//
// Design language: open SummaryBand hero + flat GlassCards on black —
// identical bones to Activity/Bills so it reads as a native sibling screen.

public struct MerchantDetailView: View {
    @Environment(\.dismiss) private var dismiss

    private let merchant: String
    private let userId: String
    private let currencyCode: String
    @Bindable private var viewModel: MerchantDetailViewModel

    public init(
        merchant: String,
        userId: String,
        currencyCode: String,
        viewModel: MerchantDetailViewModel
    ) {
        self.merchant = merchant
        self.userId = userId
        self.currencyCode = currencyCode
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    header
                    hero

                    if viewModel.isLoading && viewModel.transactions.isEmpty {
                        ScreenStatusBanner("Loading history", style: .info, isLoading: true)
                    } else if let error = viewModel.errorMessage {
                        ScreenErrorBanner(error)
                    } else if viewModel.transactions.isEmpty {
                        EmptyStateView(
                            icon: "magnifyingglass",
                            title: "No recent activity",
                            message: "Nothing from \(merchant) in the last 6 months."
                        )
                        .padding(.top, SpendWiseSpacing.xl)
                    } else {
                        trendSection
                        historySection
                    }

                    Spacer(minLength: SpendWiseSpacing.xxl)
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.lg)
            }
            .spendWiseScreenBackground()
            .navigationTitle(merchant)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
            .task {
                await viewModel.load(userId: userId, merchant: merchant)
            }
            .refreshable {
                await viewModel.load(userId: userId, merchant: merchant)
            }
        }
    }

    // MARK: - Header (icon + recurring badge)

    private var header: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            MerchantLogoView(merchant: merchant, category: viewModel.primaryCategory, size: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text(merchant)
                    .font(SpendWiseFont.headline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Text(CategoryIcon.info(for: viewModel.primaryCategory).label)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer(minLength: 0)

            if viewModel.isRecurring {
                HStack(spacing: 4) {
                    Image(systemName: "repeat")
                        .font(.caption2.weight(.semibold))
                    Text("Recurring")
                        .font(SpendWiseFont.caption)
                }
                .foregroundStyle(SpendWiseColors.accentCyan)
                .padding(.horizontal, SpendWiseSpacing.md)
                .padding(.vertical, 5)
                .background(SpendWiseColors.accentCyan.opacity(0.12))
                .clipShape(Capsule())
                .accessibilityLabel("This merchant has a recurring bill")
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        SummaryBand(
            primary: .init(
                label: "Spent · last 6 months",
                value: CurrencyFormatter.format(viewModel.totalSpent, currencyCode: currencyCode)
            ),
            secondary: [
                .init(
                    label: viewModel.transactionCount == 1 ? "visit" : "visits",
                    value: "\(viewModel.transactionCount)"
                ),
                .init(
                    label: "avg",
                    value: CurrencyFormatter.format(viewModel.averageAmount, currencyCode: currencyCode)
                )
            ]
        )
    }

    // MARK: - Monthly trend

    private var trendSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader("Monthly Trend")

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                let maxTotal = viewModel.monthlySpend.map(\.total).max() ?? 1

                HStack(alignment: .bottom, spacing: SpendWiseSpacing.sm) {
                    ForEach(viewModel.monthlySpend) { month in
                        VStack(spacing: 6) {
                            Text(shortAmount(month.total))
                                .font(SpendWiseFont.label)
                                .foregroundStyle(month.total > 0 ? SpendWiseColors.textSecondary : .clear)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)

                            let ratio = maxTotal > 0
                                ? CGFloat(NSDecimalNumber(decimal: month.total / maxTotal).doubleValue)
                                : 0
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(month.total > 0 ? SpendWiseColors.accentBlue.opacity(0.7) : SpendWiseColors.progressTrack)
                                .frame(height: max(4, ratio * 64))

                            Text(month.label)
                                .font(.caption2)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(month.label): \(CurrencyFormatter.format(month.total, currencyCode: currencyCode))")
                    }
                }
                .frame(height: 110, alignment: .bottom)
                .animation(SpendWiseAnimation.springSlow, value: viewModel.monthlySpend)
            }
        }
    }

    private func shortAmount(_ amount: Decimal) -> String {
        let value = NSDecimalNumber(decimal: amount).doubleValue
        if value >= 1000 {
            return String(format: "%.1fk", value / 1000)
        }
        return String(format: "%.0f", value)
    }

    // MARK: - History
    //
    // The diary treatment, same grammar as Activity: months read as
    // CHAPTERS — a small-caps month line with its total, then one calm
    // card of that month's visits.

    private struct MonthChapter: Identifiable {
        let id: String
        let title: String
        let expenses: [Expense]
        let total: Decimal
    }

    private static let chapterTitleFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"; return f
    }()

    private var monthChapters: [MonthChapter] {
        var order: [String] = []
        var buckets: [String: [Expense]] = [:]
        for expense in viewModel.transactions.prefix(60) {
            let key = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(expense)
        }
        return order.map { key in
            let expenses = buckets[key] ?? []
            let title = MonthKeyNavigator.date(from: key, calendar: Calendar.current)
                .map { Self.chapterTitleFormatter.string(from: $0) } ?? key
            return MonthChapter(
                id: key,
                title: title,
                expenses: expenses,
                total: expenses.reduce(Decimal.zero) { $0 + $1.budgetAmount }
            )
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader("History", trailing: .count(viewModel.transactionCount))

            ForEach(monthChapters) { chapter in
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(chapter.title.uppercased())
                            .font(SpendWiseFont.label)
                            .tracking(0.8)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                        Spacer()
                        Text(CurrencyFormatter.format(chapter.total, currencyCode: currencyCode))
                            .font(SpendWiseFont.label.monospacedDigit().weight(.semibold))
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                    .padding(.horizontal, SpendWiseSpacing.xs)
                    .accessibilityElement(children: .combine)

                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                        VStack(spacing: 2) {
                            ForEach(Array(chapter.expenses.enumerated()), id: \.element.id) { index, expense in
                                if index > 0 {
                                    Divider().overlay(SpendWiseColors.separator)
                                }
                                historyRow(expense)
                            }
                        }
                    }
                }
            }
        }
    }

    private func historyRow(_ expense: Expense) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            CategoryIconView(category: expense.category, size: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(expense.date.formatted(date: .abbreviated, time: .omitted))
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                if !expense.note.isEmpty {
                    Text(expense.note)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            // Bridge-aware, same as Activity: split-linked visits lead with
            // YOUR share; the fronted total becomes the caption.
            VStack(alignment: .trailing, spacing: 2) {
                Text(CurrencyFormatter.format(expense.budgetAmount, currencyCode: expense.currency))
                    .font(SpendWiseFont.amount)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                if expense.isSplitLinked, expense.budgetAmount != expense.amount {
                    Text("of \(CurrencyFormatter.format(expense.amount, currencyCode: expense.currency))")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }
        }
        .padding(.vertical, SpendWiseSpacing.sm)
        .accessibilityElement(children: .combine)
    }
}
#endif
