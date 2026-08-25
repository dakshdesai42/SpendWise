#if canImport(SwiftUI)
import SwiftUI

public struct NativeBudgetView: View {
    @Bindable private var viewModel: BudgetViewModel
    private let userId: String
    private let currencyCode: String
    private let toastManager: ToastManager?
    private let goals: SavingsGoalViewModel?
    private let onBudgetChanged: (() -> Void)?
    private let editPresentationToken: Int

    @State private var showDeleteConfirm = false
    @State private var showEditSheet = false
    /// FUSION: one category unfolds its arithmetic at a time.
    @State private var expandedCategory: String?
    /// CONNECTED ENGINES: under-pace surplus offered to the top goal.
    @State private var surplusGoal: SavingsGoal?
    @State private var monthLoadTask: Task<Void, Never>?
    @State private var isBuildingFromLastMonth = false

    public init(
        viewModel: BudgetViewModel,
        userId: String = "",
        currencyCode: String = "USD",
        toastManager: ToastManager? = nil,
        editPresentationToken: Int = 0,
        goals: SavingsGoalViewModel? = nil,
        onBudgetChanged: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
        self.toastManager = toastManager
        self.editPresentationToken = editPresentationToken
        self.goals = goals
        self.onBudgetChanged = onBudgetChanged
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            mainContent
            if viewModel.budget != nil {
                fabButton
            }
        }
        .spendWiseScreenBackground()
        .onChange(of: editPresentationToken) { _, nextToken in
            guard nextToken > 0 else { return }
            HapticFeedback.medium()
            showEditSheet = true
        }
        .sheet(isPresented: $showEditSheet, onDismiss: {
            viewModel.cancelEditing()
        }) {
            BudgetEditSheet(
                existingCategories: budgetEditRows,
                currencyCode: currencyCode,
                availableCategories: viewModel.availableCategories,
                displayName: { viewModel.displayName(for: $0) },
                onSave: { rows in
                    viewModel.editCategories = rows
                    let success = await viewModel.save(userId: userId)
                    if success {
                        toastManager?.show("Budget saved", style: .success)
                        onBudgetChanged?()
                    }
                    return success
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
        }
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
                        toastManager?.show(Strings.Budget.budgetDeleted, style: .success)
                        onBudgetChanged?()
                    } else {
                        HapticFeedback.error()
                        toastManager?.show(Strings.Budget.failedToDelete, style: .error)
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
            VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                monthRow

                if viewModel.isLoading && viewModel.budget == nil {
                    loadingState
                } else if let error = viewModel.errorMessage, viewModel.budget == nil {
                    errorState(error)
                } else if let budget = viewModel.budget, budget.overall > 0 {
                    viewModeContent(budget)
                } else {
                    emptyState
                }

                Spacer(minLength: 140)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.top, SpendWiseSpacing.sm)
        }
        .refreshable {
            HapticFeedback.light()
            await viewModel.load(userId: userId)
        }
    }

    // MARK: - Month Row
    //
    // Same compact grammar as Activity's hero: chevrons at the edges, the
    // small-caps month in the middle opening the jump-to-month grid.
    private var monthRow: some View {
        MonthNavigator(
            monthKey: viewModel.month,
            isAtCurrentMonth: isCurrentMonth,
            onPrevious: {
                viewModel.moveToPreviousMonth()
                scheduleMonthLoad()
            },
            onNext: {
                viewModel.moveToNextMonth()
                scheduleMonthLoad()
            },
            onSelectMonth: { month in
                selectMonth(month)
            }
        )
    }

    private func selectMonth(_ month: String) {
        var steps = 0
        while viewModel.month != month, steps < 240 {
            if month < viewModel.month {
                viewModel.moveToPreviousMonth()
            } else {
                viewModel.moveToNextMonth()
            }
            steps += 1
        }
        scheduleMonthLoad()
    }

    private var isCurrentMonth: Bool {
        viewModel.month == MonthKeyFormatter.monthKey(for: Date())
    }

    private static let monthYearFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"; return f
    }()

    /// Used by the delete-confirmation copy (the navigator renders its own label).
    private var formattedMonth: String {
        guard let date = MonthKeyNavigator.date(from: viewModel.month) else { return viewModel.month }
        return Self.monthYearFormatter.string(from: date)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            EmptyStateView(
                icon: "chart.pie",
                title: "No budget yet",
                message: "Set a monthly limit to unlock pacing, safe-to-spend, and alerts.",
                action: .init(title: "Set Budget", icon: "plus") {
                    HapticFeedback.medium()
                    showEditSheet = true
                }
            )

            // Smart setup: propose a budget from last month's REAL spending
            // — every category used, rounded to friendly numbers. Nothing
            // saves until the user reviews it in the editor.
            Button {
                guard !isBuildingFromLastMonth else { return }
                HapticFeedback.light()
                isBuildingFromLastMonth = true
                Task {
                    let built = await viewModel.startEditingFromLastMonth(userId: userId)
                    isBuildingFromLastMonth = false
                    if built {
                        showEditSheet = true
                    } else if let message = viewModel.errorMessage {
                        toastManager?.show(message, style: .warning)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isBuildingFromLastMonth ? "hourglass" : "wand.and.stars")
                        .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                    Text(isBuildingFromLastMonth ? "Reading last month…" : "Start from last month's spending")
                        .font(SpendWiseFont.caption.weight(.semibold))
                }
                .foregroundStyle(SpendWiseColors.accentBlue)
                .padding(.horizontal, SpendWiseSpacing.lg)
                .padding(.vertical, 9)
                .background(SpendWiseColors.blueSelectedSurface)
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(SpendWiseColors.accentBlue.opacity(0.25), lineWidth: 0.7)
                )
            }
            .buttonStyle(.spendWiseTappable)
            .disabled(isBuildingFromLastMonth)
            .accessibilityHint("Builds a draft budget from last month's spending for you to review")
        }
    }

    // MARK: - Loading

    private var loadingState: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
            // Hero card skeleton (overall budget + progress)
            SkeletonView.BudgetProgressCard()

            // Category breakdown skeleton
            SkeletonView.SectionHeader()
            ForEach(0..<5, id: \.self) { _ in
                SkeletonView.BudgetRow()
            }

            // Action buttons skeleton
            HStack(spacing: SpendWiseSpacing.md) {
                SkeletonView.Bar(width: 100, height: 36)
                SkeletonView.Bar(width: 100, height: 36)
            }
        }
        .padding(.top, SpendWiseSpacing.sm)
    }

    private func errorState(_ message: String) -> some View {
        ScreenErrorState(message: message) {
            HapticFeedback.light()
            scheduleMonthLoad()
        }
    }

    // MARK: - View Mode

    private func viewModeContent(_ budget: BudgetData) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
            if viewModel.isLoading {
                ScreenStatusBanner("Refreshing Budget", style: .info, isLoading: true)
            }

            heroCard(budget)
            unconvertedBudgetNotice
            if viewModel.unconvertedSpendByCurrency.isEmpty {
                budgetPulse
                surplusToGoalCard
            }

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

    @ViewBuilder
    private var unconvertedBudgetNotice: some View {
        if !viewModel.unconvertedSpendByCurrency.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(viewModel.unconvertedSpendByCurrency.keys.sorted(), id: \.self) { code in
                    Text("Plus \(CurrencyFormatter.format(viewModel.unconvertedSpendByCurrency[code] ?? .zero, currencyCode: code)) not converted")
                }
                Text("Safe-to-spend and projections are paused until those entries have a conversion.")
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
            .font(SpendWiseFont.caption)
            .foregroundStyle(SpendWiseColors.accentOrange)
            .padding(.horizontal, SpendWiseSpacing.xs)
        }
    }

    /// The hero is the LIVE number — what's left (or how far over) — in
    /// the app's centered-statement grammar. The limit becomes context in
    /// the caption; over-budget is the one state that earns the glow.
    private func heroCard(_ budget: BudgetData) -> some View {
        let remaining = viewModel.remaining
        let isOver = remaining < 0
        let daysLeft = viewModel.insights?.daysRemainingInclusive

        return VStack(spacing: SpendWiseSpacing.lg) {
            VStack(spacing: 6) {
                Text(isOver ? "OVER BUDGET BY" : "LEFT THIS MONTH")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .tracking(1.2)

                Text(CurrencyFormatter.format(isOver ? -remaining : remaining, currencyCode: currencyCode))
                    .font(SpendWiseFont.heroAmountCompact)
                    .foregroundStyle(isOver ? SpendWiseColors.accentRed : SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                Text(heroCaption(budget, daysLeft: daysLeft))
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
            .frame(maxWidth: .infinity)

            BudgetProgressBar(progress: viewModel.budgetProgress, height: 8, showLabel: false)
                .accessibilityLabel("Budget progress: \(Int(min(viewModel.budgetProgress, 1) * 100)) percent used")
        }
        .padding(.vertical, SpendWiseSpacing.md)
        .accessibilityElement(children: .combine)
    }

    private func heroCaption(_ budget: BudgetData, daysLeft: Int?) -> String {
        var parts = [
            "\(CurrencyFormatter.format(viewModel.totalSpent, currencyCode: currencyCode)) of \(CurrencyFormatter.format(budget.overall, currencyCode: currencyCode))"
        ]
        if let daysLeft {
            parts.append("\(daysLeft) day\(daysLeft == 1 ? "" : "s") left")
        }
        return parts.joined(separator: " · ")
    }

    /// The budget's vital signs — same tile pattern as a group's Pulse.
    /// "₹1,200 ahead of plan — move it to Goa fund?" Shown only when the
    /// projection lands meaningfully under budget AND a goal wants money.
    @ViewBuilder
    private var surplusToGoalCard: some View {
        if let insights = viewModel.insights,
           insights.budget > 0,
           let goal = goals?.goals.first(where: { $0.isActive && !$0.isCompleted }) {
            let surplus = insights.budget - insights.bestProjectedSpend
            if surplus >= 100 {
                Button {
                    HapticFeedback.medium()
                    surplusGoal = goal
                } label: {
                    HStack(spacing: SpendWiseSpacing.md) {
                        Image(systemName: "arrow.uturn.right.circle.fill")
                            .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.accentGreen)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(CurrencyFormatter.format(surplus, currencyCode: currencyCode)) ahead of plan")
                                .font(SpendWiseFont.callout.weight(.semibold))
                                .foregroundStyle(SpendWiseColors.textPrimary)
                            Text("Move it to \(goal.name)?")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Text("Move")
                            .font(SpendWiseFont.caption.weight(.semibold))
                            .foregroundStyle(SpendWiseColors.accentGreen)
                            .padding(.horizontal, SpendWiseSpacing.md)
                            .padding(.vertical, 6)
                            .background(SpendWiseColors.accentGreen.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .padding(SpendWiseSpacing.lg)
                    .background(SpendWiseColors.accentGreen.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel("\(CurrencyFormatter.format(surplus, currencyCode: currencyCode)) ahead of plan. Move it to \(goal.name)?")
                .sheet(item: $surplusGoal) { goal in
                    GoalContributionSheet(
                        goal: goal,
                        currencyCode: currencyCode,
                        initialAmount: surplus
                    ) { amount in
                        guard let goals else { return false }
                        return await goals.addSavings(userId: userId, goalId: goal.id, amount: amount)
                    }
                    .presentationDetents([.large])
                }
            }
        }
    }

    @ViewBuilder
    private var budgetPulse: some View {
        if let insights = viewModel.insights {
            let overspending = insights.bestProjectedOverage > 0
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SpendWiseSpacing.md) {
                    pulseTile(
                        title: "Safe today",
                        value: CurrencyFormatter.format(max(0, insights.safeToSpendToday), currencyCode: currencyCode),
                        caption: "to stay on budget",
                        tint: SpendWiseColors.accentGreen
                    )
                    pulseTile(
                        title: "Daily average",
                        value: CurrencyFormatter.format(insights.averageDailySpend, currencyCode: currencyCode),
                        caption: "over \(insights.daysElapsed) day\(insights.daysElapsed == 1 ? "" : "s")",
                        tint: SpendWiseColors.textPrimary
                    )
                    pulseTile(
                        title: "Projected",
                        value: CurrencyFormatter.format(insights.bestProjectedSpend, currencyCode: currencyCode),
                        caption: overspending
                            ? "≈ \(CurrencyFormatter.format(insights.bestProjectedOverage, currencyCode: currencyCode)) over"
                            : "on track",
                        tint: overspending ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen
                    )
                }
                .padding(.vertical, 2)
            }
            .accessibilityLabel("Budget stats")

            // Why the projection says what it says — the prediction engine
            // explains itself in one quiet sentence.
            if let explanation = insights.prediction?.explanation, !explanation.isEmpty {
                Text(explanation)
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, SpendWiseSpacing.xs)
            }
        }
    }

    private func pulseTile(title: String, value: String, caption: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text(value)
                .font(SpendWiseFont.callout.monospacedDigit().weight(.bold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.numericText())
            Text(caption)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, SpendWiseSpacing.lg)
        .padding(.vertical, SpendWiseSpacing.md)
        .frame(minWidth: 116, alignment: .leading)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }



    private func categoryBreakdown(_ budget: BudgetData) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("CATEGORY BUDGETS")
                .font(SpendWiseFont.label)
                .tracking(0.8)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .padding(.horizontal, SpendWiseSpacing.xs)

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: SpendWiseSpacing.md) {
                    let sortedCategories = budget.categories.sorted { lhs, rhs in
                        let lhsOver = (viewModel.spentByCategory[lhs.key] ?? 0) - lhs.value
                        let rhsOver = (viewModel.spentByCategory[rhs.key] ?? 0) - rhs.value
                        if lhsOver > 0 && rhsOver <= 0 { return true }
                        if lhsOver <= 0 && rhsOver > 0 { return false }
                        return lhs.value > rhs.value
                    }
                    ForEach(Array(sortedCategories.enumerated()), id: \.element.key) { _, entry in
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

    /// FUSION lean row: icon · name · bar · "left/over" column. Tap unfolds
    /// spent-of-limit, percent, and what's safe per day for the rest of the
    /// month — arithmetic on request, not by default.
    private func categoryProgressRow(category: String, budgeted: Decimal, spent: Decimal) -> some View {
        let progress = budgeted > 0
            ? NSDecimalNumber(decimal: spent).doubleValue / NSDecimalNumber(decimal: budgeted).doubleValue
            : 0
        let diff = budgeted - spent
        let isOver = diff < 0
        let isExpanded = expandedCategory == category

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Button {
                HapticFeedback.light()
                withAnimation(SpendWiseAnimation.snappy) {
                    expandedCategory = isExpanded ? nil : category
                }
            } label: {
                VStack(spacing: SpendWiseSpacing.sm) {
                    HStack(spacing: SpendWiseSpacing.md) {
                        CategoryIconView(category: category, size: 32)

                        Text(viewModel.displayName(for: category))
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .lineLimit(1)

                        Spacer(minLength: SpendWiseSpacing.md)

                        MoneyStatusColumn(
                            label: isOver ? "over" : "left",
                            amount: abs(diff),
                            currencyCode: currencyCode,
                            tint: isOver ? SpendWiseColors.accentRed : SpendWiseColors.accentGreen
                        )
                    }

                    BudgetProgressBar(progress: progress, height: 4)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityHint(isExpanded ? "Hides the breakdown" : "Shows spent, limit, and daily pace")

            if isExpanded {
                HStack(spacing: 6) {
                    Text("\(CurrencyFormatter.format(spent, currencyCode: currencyCode)) of \(CurrencyFormatter.format(budgeted, currencyCode: currencyCode))")
                    Text("· \(Int(min(progress, 1) * 100))%")
                        .foregroundStyle(SpendWiseColors.budgetColor(progress: progress))
                    if !isOver, let safePerDay = categorySafePerDay(remaining: diff) {
                        Text("· \(CurrencyFormatter.format(safePerDay, currencyCode: currencyCode))/day safe")
                            .foregroundStyle(SpendWiseColors.accentGreen)
                    }
                    Spacer(minLength: 0)
                }
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .padding(.leading, 32 + SpendWiseSpacing.md)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(viewModel.displayName(for: category)): \(isOver ? "over by" : "") \(CurrencyFormatter.format(abs(diff), currencyCode: currencyCode)) \(isOver ? "" : "left")")
    }

    /// Remaining ÷ days left this month — the unfold's one smart line.
    private func categorySafePerDay(remaining: Decimal) -> Decimal? {
        guard remaining > 0 else { return nil }
        let calendar = Calendar.current
        let today = Date()
        guard let range = calendar.range(of: .day, in: .month, for: today) else { return nil }
        let daysLeft = range.count - calendar.component(.day, from: today) + 1
        guard daysLeft > 0 else { return nil }
        return remaining / Decimal(daysLeft)
    }


    private var editBudgetButton: some View {
        Button {
            HapticFeedback.medium()
            showEditSheet = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "pencil")
                    .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                Text("Edit Budget")
                    .font(SpendWiseFont.callout)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .glassEffect(.regular, in: .rect(cornerRadius: SpendWiseRadius.md))
        }
        .buttonStyle(.spendWiseTappable)
    }

    private var deleteBudgetButton: some View {
        Button {
            HapticFeedback.light()
            showDeleteConfirm = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                Text("Delete Budget")
                    .font(SpendWiseFont.callout)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .glassEffect(.regular.tint(.red).interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
        }
        .buttonStyle(.spendWiseTappable)
    }

    // MARK: - Budget Edit Rows (for sheet initialization)

    private var budgetEditRows: [BudgetCategoryRow] {
        // A smart-setup draft (built from last month) takes precedence over
        // the saved budget so the editor opens pre-filled for review.
        if viewModel.isEditing, !viewModel.editCategories.isEmpty {
            return viewModel.editCategories
        }
        guard let budget = viewModel.budget, !budget.categories.isEmpty else { return [] }
        return budget.categories.map { key, value in
            BudgetCategoryRow(name: key, amount: "\(value)")
        }.sorted { $0.name < $1.name }
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        ScreenErrorBanner(message)
    }

    // MARK: - FAB

    private var fabButton: some View {
        IconButton("pencil", size: .large, tint: .accent) {
            HapticFeedback.medium()
            showEditSheet = true
        }
        .accessibilityLabel("Edit budget")
        .accessibilityHint("Opens the budget editor")
        .padding(.trailing, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.xxl)
    }

    private func scheduleMonthLoad() {
        monthLoadTask?.cancel()
        monthLoadTask = Task {
            await viewModel.load(userId: userId)
        }
    }
}
#endif
