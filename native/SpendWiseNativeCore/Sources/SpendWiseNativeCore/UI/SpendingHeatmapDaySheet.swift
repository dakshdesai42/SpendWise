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
                    categoryBreakdown
                    expensesList
                }
                .padding(SpendWiseSpacing.xl)
            }
            .background(SpendWiseColors.background.ignoresSafeArea())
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
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            #endif
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(spacing: 6) {
            Text(Self.dateFormatter.string(from: day.date))
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text(CurrencyFormatter.format(day.total, currencyCode: currencyCode))
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(SpendWiseColors.textPrimary)
            Text("\(day.expenses.count) transaction\(day.expenses.count == 1 ? "" : "s")")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
        }
        .frame(maxWidth: .infinity)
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
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(SpendWiseColors.textPrimary)
                    }

                    if key != sorted.last?.key {
                        Divider()
                            .background(SpendWiseColors.surfaceBorder)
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
                        CategoryIconView(category: CategoryResolver.key(for: expense), size: 28)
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
                        Text(CurrencyFormatter.format(expense.amount, currencyCode: currencyCode))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(SpendWiseColors.accentRed)
                    }

                    if expense.id != day.expenses.sorted(by: { $0.amount > $1.amount }).last?.id {
                        Divider()
                            .background(SpendWiseColors.surfaceBorder)
                    }
                }
            }
        }
    }
}
#endif
