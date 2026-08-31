#if canImport(SwiftUI)
import SwiftUI

// MARK: - ExpenseDetailSheet
//
// "What IS this expense?" — the answer, before any form. The amount as a
// statement, the facts underneath, and the THREADS that make the app one
// brain: its split share, its bill, its budget envelope. Edit lives one
// tap deeper, where changing things belongs.
public struct ExpenseDetailSheet: View {
    @Environment(\.dismiss) private var dismiss

    public struct BudgetThread: Equatable {
        public let text: String        // "Food at 82% of budget"
        public let fraction: Double    // 0...1+ for the tint
        public init(text: String, fraction: Double) {
            self.text = text
            self.fraction = fraction
        }
    }

    private let expense: Expense
    private let linkedRule: RecurringRule?
    private let budgetThread: BudgetThread?
    private let onEdit: () -> Void
    private let onOpenSplit: (() -> Void)?
    private let onOpenBills: (() -> Void)?

    public init(
        expense: Expense,
        linkedRule: RecurringRule? = nil,
        budgetThread: BudgetThread? = nil,
        onEdit: @escaping () -> Void,
        onOpenSplit: (() -> Void)? = nil,
        onOpenBills: (() -> Void)? = nil
    ) {
        self.expense = expense
        self.linkedRule = linkedRule
        self.budgetThread = budgetThread
        self.onEdit = onEdit
        self.onOpenSplit = onOpenSplit
        self.onOpenBills = onOpenBills
    }

    public var body: some View {
        // Pushed as the expense's own page; Edit stays in the bar, the
        // back button replaces "Done".
        Group {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    hero
                    factsCard
                    threadsSection
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.md)
                .padding(.bottom, SpendWiseSpacing.xxl)
            }
            .spendWiseScreenBackground()
            .navigationTitle(expense.type == .income ? "Income" : "Expense")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Edit") {
                        HapticFeedback.light()
                        dismiss()
                        onEdit()
                    }
                    .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: 8) {
            MerchantLogoView(
                merchant: expense.cleanedMerchantName,
                category: expense.category,
                size: 52
            )

            Text(CurrencyFormatter.format(expense.amount, currencyCode: expense.currency))
                .font(SpendWiseFont.heroAmountCompact)
                .foregroundStyle(expense.type == .income ? SpendWiseColors.accentGreen : SpendWiseColors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(expense.cleanedMerchantName)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.md)
        .accessibilityElement(children: .combine)
    }

    // MARK: Facts

    private var factsCard: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(spacing: SpendWiseSpacing.md) {
                factRow(
                    label: "Category",
                    value: CategoryIcon.info(for: CategoryResolver.key(for: expense)).label
                )
                Divider().overlay(SpendWiseColors.separator)
                factRow(
                    label: "Date",
                    value: expense.date.formatted(date: .long, time: .omitted)
                )
                if !expense.note.isEmpty {
                    Divider().overlay(SpendWiseColors.separator)
                    factRow(label: "Note", value: expense.note)
                }
            }
        }
    }

    private func factRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
            Spacer(minLength: SpendWiseSpacing.md)
            Text(value)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: Threads — where the app becomes one brain.

    @ViewBuilder
    private var threadsSection: some View {
        let hasThreads = expense.splitExpenseId != nil || linkedRule != nil || budgetThread != nil
        if hasThreads {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                Text("CONNECTED")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .tracking(1.2)

                VStack(spacing: SpendWiseSpacing.sm) {
                    if expense.splitExpenseId != nil {
                        threadRow(
                            icon: "person.2.fill",
                            tint: SpendWiseColors.accentCyan,
                            title: splitThreadText,
                            actionLabel: onOpenSplit != nil ? "Open Split" : nil,
                            action: onOpenSplit
                        )
                    }

                    if let rule = linkedRule {
                        threadRow(
                            icon: "arrow.trianglehead.2.clockwise",
                            tint: SpendWiseColors.accentBlue,
                            title: "Tracked as a bill — \(rule.note.isEmpty ? "recurring" : rule.note) \(frequencyLabel(rule.frequency))",
                            actionLabel: onOpenBills != nil ? "Open Bills" : nil,
                            action: onOpenBills
                        )
                    }

                    if let budgetThread {
                        threadRow(
                            icon: "chart.pie.fill",
                            tint: SpendWiseColors.budgetColor(progress: budgetThread.fraction),
                            title: budgetThread.text,
                            actionLabel: nil,
                            action: nil
                        )
                    }
                }
            }
        }
    }

    private var splitThreadText: String {
        if let share = expense.splitShareAmount {
            if share == 0 {
                return "Split with friends — your share is covered"
            }
            return "Covers your \(CurrencyFormatter.format(share, currencyCode: expense.currency)) share of a split"
        }
        return "Linked to a split with friends"
    }

    private func frequencyLabel(_ frequency: RecurringFrequency) -> String {
        switch frequency {
        case .daily: return "daily"
        case .weekly: return "weekly"
        case .monthly: return "monthly"
        case .yearly: return "yearly"
        }
    }

    private func threadRow(
        icon: String,
        tint: Color,
        title: String,
        actionLabel: String?,
        action: (() -> Void)?
    ) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: icon)
                .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.12))
                .clipShape(Circle())

            Text(title)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            if let actionLabel, let action {
                Button {
                    HapticFeedback.light()
                    dismiss()
                    action()
                } label: {
                    Text(actionLabel)
                        .font(SpendWiseFont.caption.weight(.semibold))
                        .foregroundStyle(tint)
                }
                .buttonStyle(.spendWiseTappable)
            }
        }
        .padding(SpendWiseSpacing.md)
        .background(tint.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
#endif
