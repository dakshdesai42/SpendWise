#if canImport(SwiftUI)
import SwiftUI

public struct NativeBudgetView: View {
    @Bindable private var viewModel: BudgetViewModel
    private let userId: String
    private let currencyCode: String
    private let toastManager: ToastManager?
    private let onBudgetChanged: (() -> Void)?

    @State private var showDeleteConfirm = false

    public init(
        viewModel: BudgetViewModel,
        userId: String = "",
        currencyCode: String = "USD",
        toastManager: ToastManager? = nil,
        onBudgetChanged: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
        self.toastManager = toastManager
        self.onBudgetChanged = onBudgetChanged
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            mainContent
            if !viewModel.isEditing, viewModel.budget != nil {
                fabButton
            }
        }
        .background(SpendWiseColors.background.ignoresSafeArea())
        .confirmationDialog(
            "Delete Budget",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                Task {
                    HapticFeedback.medium()
                    let success = await viewModel.deleteBudget(userId: userId)
                    if success {
                        HapticFeedback.success()
                        toastManager?.show("Budget deleted", style: .success)
                        onBudgetChanged?()
                    } else {
                        HapticFeedback.error()
                        toastManager?.show("Failed to delete budget", style: .error)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let budget = viewModel.budget {
                Text("Delete \(CurrencyFormatter.format(budget.overall, currencyCode: currencyCode)) budget for \(formattedMonth)? This cannot be undone.")
            }
        }
    }

    private var mainContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                monthSelector

                if viewModel.isLoading {
                    loadingState
                } else if viewModel.isEditing {
                    editModeContent
                } else if let budget = viewModel.budget, budget.overall > 0 {
                    viewModeContent(budget)
                } else {
                    emptyState
                }

                Spacer(minLength: 100)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.top, SpendWiseSpacing.sm)
        }
        .refreshable {
            HapticFeedback.light()
            await viewModel.load(userId: userId)
        }
    }

    // MARK: - Month Selector

    private var monthSelector: some View {
        HStack {
            Button {
                HapticFeedback.selection()
                viewModel.moveToPreviousMonth()
                Task { await viewModel.load(userId: userId) }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isEditing)

            Spacer()

            Text(formattedMonth)
                .font(SpendWiseFont.title2)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .contentTransition(.numericText())
                .animation(.spring(response: 0.3), value: viewModel.month)

            Spacer()

            Button {
                HapticFeedback.selection()
                viewModel.moveToNextMonth()
                Task { await viewModel.load(userId: userId) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isCurrentMonth ? SpendWiseColors.textTertiary : SpendWiseColors.textSecondary)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(isCurrentMonth || viewModel.isEditing)
        }
    }

    private var formattedMonth: String {
        guard let date = MonthKeyNavigator.date(from: viewModel.month) else { return viewModel.month }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: date)
    }

    private var isCurrentMonth: Bool {
        viewModel.month == MonthKeyFormatter.monthKey(for: Date())
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            Image(systemName: "chart.pie")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(SpendWiseColors.textTertiary)

            Text("No budget yet")
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textSecondary)

            Text("Set a monthly budget to track\nyour spending by category")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .multilineTextAlignment(.center)

            Button {
                HapticFeedback.medium()
                viewModel.startEditing()
            } label: {
                Text("Set Budget")
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .glassEffect(.regular.tint(.blue).interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    // MARK: - Loading

    private var loadingState: some View {
        VStack(spacing: SpendWiseSpacing.xl) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .fill(SpendWiseColors.surface)
                    .frame(height: 60)
            }
        }
        .padding(.top, SpendWiseSpacing.sm)
    }

    // MARK: - View Mode

    private func viewModeContent(_ budget: BudgetData) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
            heroCard(budget)

            if let error = viewModel.errorMessage {
                errorBanner(error)
            }

            if !budget.categories.isEmpty {
                categoryBreakdown(budget)
            }

            editBudgetButton
            deleteBudgetButton
        }
    }

    private func heroCard(_ budget: BudgetData) -> some View {
        GlassCard(cornerRadius: SpendWiseRadius.xl, padding: SpendWiseSpacing.xxl) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                Text("MONTHLY BUDGET")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1.2)

                Text(CurrencyFormatter.format(budget.overall, currencyCode: currencyCode))
                    .font(SpendWiseFont.largeTitle())
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())

                BudgetProgressBar(progress: viewModel.budgetProgress, height: 8, showLabel: true)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Spent")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        Text(CurrencyFormatter.format(viewModel.totalSpent, currencyCode: currencyCode))
                            .font(SpendWiseFont.subheadline)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(viewModel.remaining >= 0 ? "Remaining" : "Over Budget")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        Text(CurrencyFormatter.format(viewModel.remaining >= 0 ? viewModel.remaining : -viewModel.remaining, currencyCode: currencyCode))
                            .font(SpendWiseFont.subheadline)
                            .foregroundStyle(viewModel.remaining >= 0 ? SpendWiseColors.accentGreen : SpendWiseColors.accentRed)
                    }
                }

                if let insights = viewModel.insights, insights.remaining > 0 {
                    let daysLeft = insights.daysRemainingInclusive
                    HStack(spacing: 6) {
                        Image(systemName: "calendar.day.timeline.leading")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.accentBlue)
                        Text("\(CurrencyFormatter.format(insights.safeToSpendToday, currencyCode: currencyCode))/day for \(daysLeft) remaining day\(daysLeft == 1 ? "" : "s")")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                    .padding(.horizontal, SpendWiseSpacing.md)
                    .padding(.vertical, SpendWiseSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(SpendWiseColors.accentBlue.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                }

                HStack(spacing: SpendWiseSpacing.md) {
                    budgetMetricCard(
                        title: "Safe Today",
                        value: viewModel.safeToSpendToday.map { CurrencyFormatter.format($0, currencyCode: currencyCode) } ?? "—",
                        accent: SpendWiseColors.accentGreen
                    )
                    budgetMetricCard(
                        title: "Projected Finish",
                        value: viewModel.projectedMonthEndSpend.map { CurrencyFormatter.format($0, currencyCode: currencyCode) } ?? "—",
                        accent: viewModel.insights?.isProjectedToOverspend == true ? SpendWiseColors.accentOrange : SpendWiseColors.accentBlue
                    )
                }

                if let insights = viewModel.insights, insights.isProjectedToOverspend {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.accentOrange)
                        Text("At this pace you may finish about \(CurrencyFormatter.format(insights.projectedOverage, currencyCode: currencyCode)) over budget.")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.accentOrange)
                    }
                    .padding(.horizontal, SpendWiseSpacing.md)
                    .padding(.vertical, SpendWiseSpacing.sm)
                    .background(SpendWiseColors.accentOrange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                }
            }
        }
    }

    private func budgetMetricCard(title: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .tracking(0.8)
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

    private func categoryBreakdown(_ budget: BudgetData) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("By Category")
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: SpendWiseSpacing.md) {
                    let sortedCategories = budget.categories.sorted { lhs, rhs in
                        let lhsOver = (viewModel.spentByCategory[lhs.key] ?? 0) - lhs.value
                        let rhsOver = (viewModel.spentByCategory[rhs.key] ?? 0) - rhs.value
                        if lhsOver > 0 && rhsOver <= 0 { return true }
                        if lhsOver <= 0 && rhsOver > 0 { return false }
                        return lhs.value > rhs.value
                    }
                    ForEach(Array(sortedCategories.enumerated()), id: \.offset) { _, entry in
                        categoryProgressRow(
                            category: entry.key,
                            budgeted: entry.value,
                            spent: viewModel.spentByCategory[entry.key] ?? 0
                        )
                    }
                }
            }
        }
    }

    private func categoryProgressRow(category: String, budgeted: Decimal, spent: Decimal) -> some View {
        let progress = budgeted > 0
            ? NSDecimalNumber(decimal: spent).doubleValue / NSDecimalNumber(decimal: budgeted).doubleValue
            : 0
        let diff = budgeted - spent
        let isOver = diff < 0

        return VStack(spacing: SpendWiseSpacing.sm) {
            HStack(spacing: SpendWiseSpacing.md) {
                CategoryIconView(category: category, size: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.displayName(for: category))
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text("\(CurrencyFormatter.format(spent, currencyCode: currencyCode)) of \(CurrencyFormatter.format(budgeted, currencyCode: currencyCode))")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(Int(min(progress, 1) * 100))%")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.budgetColor(progress: progress))
                    Text(isOver ? "\(CurrencyFormatter.format(-diff, currencyCode: currencyCode)) over" : "\(CurrencyFormatter.format(diff, currencyCode: currencyCode)) left")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isOver ? SpendWiseColors.accentRed : SpendWiseColors.accentGreen)
                }
            }

            BudgetProgressBar(progress: progress, height: 4)
        }
    }


    private var editBudgetButton: some View {
        Button {
            HapticFeedback.medium()
            viewModel.startEditing()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "pencil")
                    .font(.system(size: 15, weight: .semibold))
                Text("Edit Budget")
                    .font(SpendWiseFont.callout)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
        }
        .buttonStyle(.plain)
    }

    private var deleteBudgetButton: some View {
        Button {
            HapticFeedback.light()
            showDeleteConfirm = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.system(size: 15, weight: .semibold))
                Text("Delete Budget")
                    .font(SpendWiseFont.callout)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .glassEffect(.regular.tint(.red).interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Edit Mode

    private var editModeContent: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
            overallDisplay

            if let error = viewModel.errorMessage {
                errorBanner(error)
            }

            categoryEditor

            addCategoryButton

            HStack(spacing: SpendWiseSpacing.md) {
                cancelButton
                saveButton
            }
        }
    }

    private var overallDisplay: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: 4) {
                Text("TOTAL BUDGET")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1)
                Text(viewModel.editOverall)
                    .font(SpendWiseFont.largeTitle(34))
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())
                Text("Auto-calculated from categories")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
    }

    private var categoryEditor: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("CATEGORIES")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            ForEach(viewModel.editCategories) { row in
                editCategoryRow(row)
            }
        }
    }

    private func editCategoryRow(_ row: BudgetCategoryRow) -> some View {
        let displayLabel = viewModel.displayName(for: row.name)

        return HStack(spacing: SpendWiseSpacing.md) {
            CategoryIconView(category: row.name, size: 36)

            Menu {
                ForEach(viewModel.availableCategories, id: \.self) { category in
                    Button {
                        viewModel.setCategoryName(id: row.id, name: category)
                    } label: {
                        let catInfo = CategoryIcon.info(for: category)
                        Label(viewModel.displayName(for: category), systemImage: catInfo.symbol)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(displayLabel)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }

            Spacer()

            TextField("0.00", text: Binding(
                get: { row.amount },
                set: { viewModel.setCategoryAmount(id: row.id, amount: $0) }
            ))
            .font(SpendWiseFont.amount)
            .foregroundStyle(SpendWiseColors.textPrimary)
            .multilineTextAlignment(.trailing)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
            .tint(SpendWiseColors.accentBlue)
            .frame(width: 100)

            Button {
                HapticFeedback.light()
                viewModel.removeCategory(id: row.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, SpendWiseSpacing.md)
        .padding(.horizontal, SpendWiseSpacing.lg)
        .glassEffect(.regular, in: .rect(cornerRadius: SpendWiseRadius.md))
    }

    private var addCategoryButton: some View {
        Button {
            HapticFeedback.light()
            viewModel.addCategory()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                Text("Add Category")
                    .font(SpendWiseFont.callout)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .glassEffect(.regular.tint(.blue).interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
        }
        .buttonStyle(.plain)
        .disabled(viewModel.editCategories.count >= viewModel.availableCategories.count)
    }

    private var cancelButton: some View {
        Button {
            HapticFeedback.light()
            viewModel.cancelEditing()
        } label: {
            Text("Cancel")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
        }
        .buttonStyle(.plain)
    }

    private var saveButton: some View {
        Button {
            HapticFeedback.medium()
            Task {
                let success = await viewModel.save(userId: userId)
                if success {
                    HapticFeedback.success()
                    toastManager?.show("Budget saved", style: .success)
                    onBudgetChanged?()
                } else {
                    HapticFeedback.error()
                }
            }
        } label: {
            HStack(spacing: 8) {
                if viewModel.isSaving {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                }
                Text("Save Budget")
                    .font(SpendWiseFont.subheadline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .glassEffect(.regular.tint(.blue).interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isSaving)
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(SpendWiseColors.accentOrange)
            Text(message)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.accentOrange)
        }
        .padding(SpendWiseSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SpendWiseColors.accentOrange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    // MARK: - FAB

    private var fabButton: some View {
        Button {
            HapticFeedback.medium()
            viewModel.startEditing()
        } label: {
            Image(systemName: "pencil")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .glassEffect(.regular.tint(.blue).interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .padding(.trailing, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.xxl)
    }
}
#endif
