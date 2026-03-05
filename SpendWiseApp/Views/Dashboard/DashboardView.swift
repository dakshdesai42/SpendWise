import SwiftUI
import Charts

struct DashboardView: View {
    @EnvironmentObject private var authService: AuthService
    @EnvironmentObject private var currencyService: CurrencyService
    @StateObject private var viewModel = DashboardViewModel()
    @State private var showExpenseForm = false
    @State private var showAddEntrySheet = false
    @State private var entryType: TransactionType = .expense
    @State private var activeInsight: InsightTab = .trend
    @State private var showGoalSheet = false

    enum InsightTab: String, CaseIterable {
        case trend = "Trend"
        case categories = "Categories"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                headerSection
                    .cardAppear(delay: 0)
                budgetOverviewCard
                    .cardAppear(delay: 0.05)
                weeklyReviewCard
                    .cardAppear(delay: 0.1)
                insightsSection
                    .cardAppear(delay: 0.15)
                recentExpensesSection
                    .cardAppear(delay: 0.2)
                upcomingBillsSection
                    .cardAppear(delay: 0.25)
                goalsSection
                    .cardAppear(delay: 0.3)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 100)
        }
        .background(Color.surfacePrimary)
        .refreshable {
            guard let uid = authService.userId else { return }
            await viewModel.refresh(userId: uid)
        }
        .task {
            guard let uid = authService.userId else { return }
            await viewModel.loadData(userId: uid)
            // Index recent expenses for Spotlight search
            await SpotlightService.shared.indexExpenses(viewModel.recentExpenses)
        }
        .sheet(isPresented: $showExpenseForm) {
            ExpenseFormView(
                entryType: entryType,
                onSubmit: { expense in
                    guard let uid = authService.userId else { return }
                    let service = ExpenseService()
                    let _ = try await service.addExpense(userId: uid, expense: expense)
                    await viewModel.refresh(userId: uid)
                }
            )
        }
        .sheet(isPresented: $showAddEntrySheet) {
            AddEntrySheet(
                onAddExpense: {
                    showAddEntrySheet = false
                    entryType = .expense
                    showExpenseForm = true
                },
                onAddIncome: {
                    showAddEntrySheet = false
                    entryType = .income
                    showExpenseForm = true
                }
            )
            .presentationDetents([.height(280)])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Dashboard")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(.textPrimary)
                Text(Formatters.monthFromKey(viewModel.currentMonth))
                    .font(.subheadline)
                    .foregroundColor(.textSecondary)
            }
            Spacer()
            Button {
                showAddEntrySheet = true
                HapticManager.light()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(Color.accentPrimary)
                    .foregroundColor(.white)
                    .clipShape(Circle())
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Budget Overview

    private var budgetOverviewCard: some View {
        GlassCard {
            VStack(spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Monthly Spending")
                            .font(.system(size: 13))
                            .foregroundColor(.textSecondary)
                        CurrencyDisplay(
                            amount: viewModel.totalSpent,
                            code: currencyService.hostCurrency,
                            style: .large
                        )
                        .foregroundColor(.textPrimary)
                    }
                    Spacer()
                    if viewModel.budget != nil {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(viewModel.isOverBudget ? "Over budget" : "Remaining")
                                .font(.system(size: 13))
                                .foregroundColor(viewModel.isOverBudget ? .danger : .textSecondary)
                            CurrencyDisplay(
                                amount: abs(viewModel.budgetRemaining),
                                code: currencyService.hostCurrency
                            )
                            .foregroundColor(viewModel.isOverBudget ? .danger : .success)
                        }
                    }
                }

                if viewModel.budget != nil {
                    BudgetProgressBar(progress: viewModel.budgetProgress)
                }

                if !viewModel.loggedToday && !viewModel.recentExpenses.isEmpty {
                    Button {
                        showAddEntrySheet = true
                    } label: {
                        Text("Nothing logged today. Add transaction")
                            .font(.system(size: 12))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.accentPrimary.opacity(0.1))
                            .foregroundColor(.accentPrimary)
                            .cornerRadius(12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.accentPrimary.opacity(0.25), lineWidth: 1)
                            )
                    }
                }
            }
        }
    }

    // MARK: - Weekly Review

    private var weeklyReviewCard: some View {
        Group {
            if let review = viewModel.weeklyReview {
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("📊 Weekly Review")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.textPrimary)
                            Spacer()
                            Text(review.changePercent)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(review.isUp ? .danger : review.isDown ? .success : .textSecondary)
                        }

                        HStack(spacing: 24) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Spent this week")
                                    .font(.caption)
                                    .foregroundColor(.textTertiary)
                                CurrencyDisplay(amount: review.total, code: currencyService.hostCurrency)
                                    .foregroundColor(.textPrimary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Transactions")
                                    .font(.caption)
                                    .foregroundColor(.textTertiary)
                                Text("\(review.count)")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundColor(.textPrimary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Top category")
                                    .font(.caption)
                                    .foregroundColor(.textTertiary)
                                Text("\(review.topCategory.icon) \(review.topCategory.label)")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.textPrimary)
                            }
                        }

                        Text(review.action)
                            .font(.system(size: 13))
                            .foregroundColor(.accentPrimary)
                    }
                }
            }
        }
    }

    // MARK: - Insights (Charts)

    private var insightsSection: some View {
        VStack(spacing: 12) {
            // Tab Picker
            HStack(spacing: 8) {
                ForEach(InsightTab.allCases, id: \.self) { tab in
                    Button {
                        activeInsight = tab
                        HapticManager.selection()
                    } label: {
                        Text(tab.rawValue)
                    }
                    .buttonStyle(PillButtonStyle(isSelected: activeInsight == tab))
                }
                Spacer()
            }

            GlassCard {
                Group {
                    switch activeInsight {
                    case .trend:
                        MonthlyTrendChart(data: viewModel.monthlyTrend, currency: currencyService.hostCurrency)
                    case .categories:
                        SpendingDonutChart(summary: viewModel.summary, currency: currencyService.hostCurrency)
                    }
                }
                .frame(height: 200)
            }
        }
    }

    // MARK: - Recent Expenses

    private var recentExpensesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent Expenses")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.textPrimary)

            if viewModel.recentExpenses.isEmpty {
                EmptyState(
                    icon: "📝",
                    title: "No expenses yet",
                    message: "Start tracking your spending",
                    buttonTitle: "Add Expense",
                    action: { showAddEntrySheet = true }
                )
                .glassCard()
            } else {
                VStack(spacing: 2) {
                    ForEach(viewModel.recentExpenses.prefix(5)) { expense in
                        ExpenseCardView(expense: expense)
                    }
                }
            }
        }
    }

    // MARK: - Upcoming Bills

    private var upcomingBillsSection: some View {
        Group {
            if !viewModel.upcomingBills.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Upcoming Bills")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.textPrimary)

                    ForEach(viewModel.upcomingBills.prefix(3)) { bill in
                        GlassCard(padding: 12) {
                            HStack {
                                let cat = Constants.category(for: bill.category, type: .expense)
                                Text(cat.icon)
                                    .font(.title3)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(bill.note ?? cat.label)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundColor(.textPrimary)
                                    Text(Formatters.shortDate(bill.date))
                                        .font(.caption)
                                        .foregroundColor(.textTertiary)
                                }
                                Spacer()
                                CurrencyDisplay(amount: bill.amount, code: currencyService.hostCurrency)
                                    .foregroundColor(.textPrimary)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Goals

    private var goalsSection: some View {
        Group {
            if !viewModel.goals.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Savings Goals")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.textPrimary)
                        Spacer()
                        Button { showGoalSheet = true } label: {
                            Image(systemName: "plus.circle")
                                .foregroundColor(.accentPrimary)
                        }
                    }

                    ForEach(viewModel.goals) { goal in
                        GlassCard(padding: 12) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(goal.title)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundColor(.textPrimary)
                                    Spacer()
                                    Text("\(goal.progressPercent)%")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(.accentPrimary)
                                }
                                BudgetProgressBar(progress: goal.progress, color: .success)
                                HStack {
                                    Text(Formatters.currency(goal.currentSaved, code: currencyService.hostCurrency))
                                        .font(.caption)
                                        .foregroundColor(.textSecondary)
                                    Spacer()
                                    Text(Formatters.currency(goal.targetAmount, code: currencyService.hostCurrency))
                                        .font(.caption)
                                        .foregroundColor(.textTertiary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Monthly Trend Chart

struct MonthlyTrendChart: View {
    let data: [(month: String, total: Double)]
    let currency: String

    var body: some View {
        if data.isEmpty {
            Text("Not enough data for trend")
                .font(.subheadline)
                .foregroundColor(.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart {
                ForEach(data, id: \.month) { item in
                    LineMark(
                        x: .value("Month", Formatters.monthFromKey(item.month)),
                        y: .value("Spent", item.total)
                    )
                    .foregroundStyle(Color.accentPrimary)
                    .interpolationMethod(.catmullRom)

                    AreaMark(
                        x: .value("Month", Formatters.monthFromKey(item.month)),
                        y: .value("Spent", item.total)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.accentPrimary.opacity(0.3), Color.accentPrimary.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic) { _ in
                    AxisValueLabel()
                        .foregroundStyle(Color.textTertiary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisValueLabel()
                        .foregroundStyle(Color.textTertiary)
                }
            }
        }
    }
}

// MARK: - Spending Donut Chart

struct SpendingDonutChart: View {
    let summary: MonthlySummary?
    let currency: String

    var body: some View {
        if let summary, !summary.categoryTotals.isEmpty {
            Chart {
                ForEach(summary.sortedCategories, id: \.category) { item in
                    let cat = Constants.expenseCategoryMap[item.category] ?? Constants.expenseCategories.last!
                    SectorMark(
                        angle: .value("Amount", item.amount),
                        innerRadius: .ratio(0.6),
                        angularInset: 2
                    )
                    .foregroundStyle(cat.color)
                    .annotation(position: .overlay) {
                        if item.amount / summary.totalSpent > 0.1 {
                            Text(cat.icon)
                                .font(.caption)
                        }
                    }
                }
            }
        } else {
            Text("No spending data")
                .font(.subheadline)
                .foregroundColor(.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
