#if canImport(SwiftUI)
import SwiftUI

/// Bottom sheet showing the spending breakdown for a single day.
public struct SpendingHeatmapDaySheet: View {
    @Environment(\.dismiss) private var dismiss

    private let day: DaySpending
    private let currencyCode: String

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d, yyyy"
        return f
    }()

    public init(day: DaySpending, currencyCode: String = "USD") {
        self.day = day
        self.currencyCode = currencyCode
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: SpendWiseSpacing.xxl) {
                    headerSection
                    unconvertedNotice
                    categoryBreakdown
                    expensesList
                }
                .padding(SpendWiseSpacing.xl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Daily Breakdown")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
            #if os(iOS)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.hidden)
        #endif
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(spacing: 6) {
            Text(Self.dateFormatter.string(from: day.date))
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text(CurrencyFormatter.format(day.total, currencyCode: currencyCode))
                .font(SpendWiseFont.scaled(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(SpendWiseColors.textPrimary)
            Text("\(day.expenses.count) transaction\(day.expenses.count == 1 ? "" : "s")")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var unconvertedNotice: some View {
        if !day.unconvertedTotalsByCurrency.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(day.unconvertedTotalsByCurrency.keys.sorted(), id: \.self) { code in
                    Text("Plus \(CurrencyFormatter.format(day.unconvertedTotalsByCurrency[code] ?? .zero, currencyCode: code)) not converted")
                }
            }
            .font(SpendWiseFont.caption)
            .foregroundStyle(SpendWiseColors.accentOrange)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Category Breakdown

    private var categoryBreakdown: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                Text("BY CATEGORY")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1)

                let sorted = day.byCategory.sorted { $0.value > $1.value }
                ForEach(sorted, id: \.key) { key, amount in
                    HStack(spacing: SpendWiseSpacing.md) {
                        CategoryIconView(category: key, size: 32)
                        Text(CategoryIcon.info(for: key).label)
                            .font(SpendWiseFont.body)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Spacer()
                        Text(CurrencyFormatter.format(amount, currencyCode: currencyCode))
                            .font(SpendWiseFont.scaled(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(SpendWiseColors.textPrimary)
                    }

                    if key != sorted.last?.key {
                        Divider().overlay(SpendWiseColors.separator)
                    }
                }
            }
        }
    }

    // MARK: - Expenses List

    private var expensesList: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                Text("TRANSACTIONS")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1)

                ForEach(day.expenses.sorted(by: { $0.amount > $1.amount }), id: \.id) { expense in
                    HStack(spacing: SpendWiseSpacing.md) {
                        MerchantLogoView(merchant: expense.cleanedMerchantName, category: CategoryResolver.key(for: expense), size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(expense.note.isEmpty ? expense.category : expense.note)
                                .font(SpendWiseFont.body)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                                .lineLimit(1)
                            if let merchant = expense.merchant, !merchant.isEmpty {
                                Text(merchant)
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Text(CurrencyFormatter.format(expense.amount, currencyCode: expense.currency))
                            .font(SpendWiseFont.scaled(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(SpendWiseColors.accentRed)
                    }

                    if expense.id != day.expenses.sorted(by: { $0.amount > $1.amount }).last?.id {
                        Divider().overlay(SpendWiseColors.separator)
                    }
                }
            }
        }
    }
}
#endif
