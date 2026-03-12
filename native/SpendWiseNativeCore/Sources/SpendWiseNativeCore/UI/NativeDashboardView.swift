#if canImport(SwiftUI)
import SwiftUI

public struct NativeDashboardView: View {
    @Bindable private var viewModel: DashboardViewModel
    private let profile: UserProfile?
    private let userId: String
    private let month: String
    private let onAddExpense: ((EntryType) -> Void)?
    private let onProfileTap: (() -> Void)?

    public init(
        viewModel: DashboardViewModel,
        profile: UserProfile? = nil,
        userId: String = "",
        month: String = "",
        onAddExpense: ((EntryType) -> Void)? = nil,
        onProfileTap: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.profile = profile
        self.userId = userId
        self.month = month
        self.onAddExpense = onAddExpense
        self.onProfileTap = onProfileTap
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                heroSection
                    .padding(.bottom, SpendWiseSpacing.xl)

                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    if let budget = viewModel.monthlyBudget {
                        budgetProgressCard(budget: budget)
                    }
                    if !viewModel.monthlyTrends.isEmpty {
                        monthlyTrendsSection
                    }
                    if !viewModel.categoryBreakdown.isEmpty {
                        categoryBreakdownSection
                    }
                    if !viewModel.upcomingBills.isEmpty {
                        upcomingBillsSection
                    }
                    if !viewModel.recentExpenses.isEmpty {
                        recentTransactionsSection
                    }
                    Spacer(minLength: 80)
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
            }
            .padding(.top, SpendWiseSpacing.sm)
        }
        .refreshable {
            HapticFeedback.light()
            guard !userId.isEmpty else { return }
            try? await viewModel.load(userId: userId, month: month.isEmpty ? MonthKeyFormatter.monthKey(for: Date()) : month)
        }
        .background(SpendWiseColors.background.ignoresSafeArea())
    }

    // MARK: - Hero Section

    private var heroSection: some View {
        VStack(spacing: 0) {
            // Top bar: greeting + profile avatar
            HStack(alignment: .top, spacing: SpendWiseSpacing.md) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(greeting)
                        .font(SpendWiseFont.title)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(currentMonthLabel)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                Button {
                    HapticFeedback.light()
                    onProfileTap?()
                } label: {
                    profileAvatar
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.bottom, SpendWiseSpacing.xxl)

            // Big centered amount
            VStack(spacing: SpendWiseSpacing.sm) {
                Text(CurrencyFormatter.format(viewModel.totalSpent, currencyCode: profile?.hostCurrency ?? "USD"))
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())

                HStack(spacing: SpendWiseSpacing.md) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10, weight: .semibold))
                        Text("\(viewModel.transactionCount) transactions")
                            .font(SpendWiseFont.caption)
                    }
                    .foregroundStyle(SpendWiseColors.textTertiary)

                    if !viewModel.upcomingBills.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "calendar.badge.clock")
                                .font(.system(size: 10, weight: .semibold))
                            Text("\(CurrencyFormatter.format(viewModel.upcomingBillsTotal, currencyCode: profile?.hostCurrency ?? "USD")) upcoming")
                                .font(SpendWiseFont.caption)
                        }
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, SpendWiseSpacing.xxl)

            // Capsule action buttons
            GlassEffectContainer {
                HStack(spacing: SpendWiseSpacing.md) {
                    Button {
                        HapticFeedback.medium()
                        onAddExpense?(.income)
                    } label: {
                        Text("Add Income")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .glassEffect(.regular.interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)

                    Button {
                        HapticFeedback.medium()
                        onAddExpense?(.expense)
                    } label: {
                        HStack(spacing: 6) {
                            Text("+")
                                .font(.system(size: 18, weight: .bold))
                            Text("Add Expense")
                                .font(.system(size: 16, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .glassEffect(.regular.tint(.blue).interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
        }
    }

    private var profileAvatar: some View {
        Image(systemName: "person.fill")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(SpendWiseColors.textSecondary)
            .frame(width: 40, height: 40)
            .glassEffect(.regular.interactive(), in: .circle)
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let name = profile?.displayName.components(separatedBy: " ").first ?? ""
        let timeGreeting: String
        if hour < 12 { timeGreeting = "Good morning" }
        else if hour < 17 { timeGreeting = "Good afternoon" }
        else { timeGreeting = "Good evening" }
        return name.isEmpty ? timeGreeting : "\(timeGreeting), \(name)"
    }

    private var currentMonthLabel: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: Date())
    }

    // MARK: - Budget Progress

    private func budgetProgressCard(budget: Decimal) -> some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                HStack {
                    Text("Budget")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Spacer()
                    Text("\(CurrencyFormatter.format(viewModel.totalSpent, currencyCode: profile?.hostCurrency ?? "USD")) / \(CurrencyFormatter.format(budget, currencyCode: profile?.hostCurrency ?? "USD"))")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                BudgetProgressBar(progress: viewModel.budgetProgress, height: 6, showLabel: false)

                HStack(spacing: SpendWiseSpacing.md) {
                    budgetInsightMetric(
                        title: "Safe Today",
                        value: viewModel.budgetInsights.map {
                            CurrencyFormatter.format($0.safeToSpendToday, currencyCode: profile?.hostCurrency ?? "USD")
                        } ?? "—",
                        accent: SpendWiseColors.accentGreen
                    )
                    budgetInsightMetric(
                        title: "Projected",
                        value: viewModel.budgetInsights.map {
                            CurrencyFormatter.format($0.projectedMonthEndSpend, currencyCode: profile?.hostCurrency ?? "USD")
                        } ?? "—",
                        accent: viewModel.budgetInsights?.isProjectedToOverspend == true ? SpendWiseColors.accentOrange : SpendWiseColors.accentBlue
                    )
                }
            }
        }
    }

    private func budgetInsightMetric(title: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .tracking(1)
            Text(value)
                .font(SpendWiseFont.callout)
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, SpendWiseSpacing.sm)
        .background(SpendWiseColors.surfaceHover)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    // MARK: - Monthly Trends

    private var monthlyTrendsSection: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            MonthlyTrendChart(
                trends: viewModel.monthlyTrends,
                currencyCode: profile?.hostCurrency ?? "USD"
            )
        }
    }

    // MARK: - Category Breakdown

    private var categoryBreakdownSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeader("Spending by Category")

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: SpendWiseSpacing.md) {
                    ForEach(Array(viewModel.categoryBreakdown.prefix(5).enumerated()), id: \.offset) { _, item in
                        categoryRow(category: item.category, amount: item.amount)
                    }
                }
            }
        }
    }

    private func categoryRow(category: String, amount: Decimal) -> some View {
        let maxAmount = viewModel.categoryBreakdown.first?.amount ?? 1
        let progress = maxAmount > 0 ? NSDecimalNumber(decimal: amount).doubleValue / NSDecimalNumber(decimal: maxAmount).doubleValue : 0
        let info = CategoryIcon.info(for: category)

        return HStack(spacing: SpendWiseSpacing.md) {
            CategoryIconView(category: category, size: 32)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(info.label)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Spacer()
                    Text(CurrencyFormatter.format(amount, currencyCode: profile?.hostCurrency ?? "USD"))
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                }

                GeometryReader { geometry in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(info.color.opacity(0.7))
                        .frame(width: geometry.size.width * progress, height: 4)
                }
                .frame(height: 4)
            }
        }
    }

    // MARK: - Upcoming Bills

    private var upcomingBillsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack {
                sectionHeader("Upcoming Bills")
                Spacer()
                Text(CurrencyFormatter.format(viewModel.upcomingBillsTotal, currencyCode: profile?.hostCurrency ?? "USD"))
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: 2) {
                    ForEach(Array(viewModel.upcomingBills.prefix(5).enumerated()), id: \.element.id) { index, bill in
                        if index > 0 {
                            Divider()
                                .background(Color.white.opacity(0.06))
                        }
                        billRow(bill)
                    }
                }
            }
        }
    }

    private func billRow(_ bill: UpcomingBill) -> some View {
        let isDueSoon = Calendar.current.dateComponents([.day], from: Date(), to: bill.dueDate).day ?? 99 < 7

        return HStack(spacing: SpendWiseSpacing.md) {
            CategoryIconView(category: bill.category, size: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(bill.cleanedMerchantName)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                HStack(spacing: 4) {
                    Text(billDateString(bill.dueDate))
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(isDueSoon ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                    if isDueSoon {
                        Text("Soon")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(SpendWiseColors.accentOrange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(SpendWiseColors.accentOrange.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }
            }

            Spacer()

            Text(CurrencyFormatter.format(bill.amount, currencyCode: bill.currency))
                .font(SpendWiseFont.amount)
                .foregroundStyle(SpendWiseColors.textPrimary)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    // MARK: - Recent Transactions

    private var recentTransactionsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeader("Recent Transactions")

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: 2) {
                    ForEach(Array(viewModel.recentExpenses.enumerated()), id: \.element.id) { index, expense in
                        if index > 0 {
                            Divider()
                                .background(Color.white.opacity(0.06))
                        }
                        recentExpenseRow(expense)
                    }
                }
            }
        }
    }

    private func recentExpenseRow(_ expense: Expense) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            CategoryIconView(category: expense.category, size: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(expense.cleanedMerchantName)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Text(expenseDateString(expense.date))
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer()

            AmountText(
                amount: expense.amount,
                type: expense.type,
                currencyCode: expense.currency,
                font: SpendWiseFont.amount
            )
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    // MARK: - Helpers

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(SpendWiseFont.subheadline)
            .foregroundStyle(SpendWiseColors.textPrimary)
    }

    private func billDateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }

    private func expenseDateString(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }
}
#endif
