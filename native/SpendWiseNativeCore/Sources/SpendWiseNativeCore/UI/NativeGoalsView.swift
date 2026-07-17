#if canImport(SwiftUI)
import SwiftUI

public struct NativeGoalsView: View {
    @Bindable private var viewModel: SavingsGoalViewModel
    private let userId: String
    private let currencyCode: String
    @State private var showAddSheet = false
    @State private var contributionGoal: SavingsGoal?
    @State private var deleteConfirmGoalId: String?
    @State private var editingGoal: SavingsGoal?
    /// FUSION: one goal unfolds at a time; the rest stay lean.
    @State private var expandedGoalId: String?

    public init(
        viewModel: SavingsGoalViewModel,
        userId: String,
        currencyCode: String = "USD"
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                goalsHero

                if viewModel.isLoading && viewModel.goals.isEmpty {
                    loadingState
                } else if let error = viewModel.errorMessage, viewModel.goals.isEmpty {
                    errorState(error)
                } else {
                    if let error = viewModel.errorMessage {
                        errorBanner(error)
                    }

                    if viewModel.goals.isEmpty {
                        emptyState
                    } else {
                        HStack(spacing: SpendWiseSpacing.sm) {
                            SectionHeader(
                                "Your Goals",
                                trailing: .count(viewModel.goals.count)
                            )
                            Button {
                                HapticFeedback.light()
                                showAddSheet = true
                            } label: {
                                Image(systemName: "plus")
                                    .font(SpendWiseFont.scaled(size: 14, weight: .bold))
                                    .foregroundStyle(SpendWiseColors.accentBlue)
                                    .frame(width: 28, height: 28)
                                    .background(SpendWiseColors.blueSelectedSurface)
                                    .clipShape(Circle())
                                    .minTouchTarget()
                            }
                            .buttonStyle(.spendWiseTappable)
                            .accessibilityLabel("Add savings goal")
                        }

                        ForEach(viewModel.goals) { goal in
                            goalCard(goal)
                        }
                    }

                    if viewModel.isLoading {
                        loadingFooter
                    }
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
        .spendWiseScreenBackground()
        .sheet(isPresented: $showAddSheet) {
            SavingsGoalSheet(currencyCode: currencyCode) { name, amount, deadline, icon in
                await viewModel.addGoal(userId: userId, name: name, targetAmount: amount, deadline: deadline, icon: icon)
            }
        }
        .sheet(item: $editingGoal) { goal in
            SavingsGoalSheet(currencyCode: currencyCode, editingGoal: goal) { name, amount, deadline, icon in
                await viewModel.updateGoal(goalId: goal.id, name: name, targetAmount: amount, deadline: deadline, icon: icon)
            }
        }
        .sheet(item: $contributionGoal) { goal in
            GoalContributionSheet(
                goal: goal,
                currencyCode: currencyCode,
                onAdd: { amount in
                    await viewModel.addSavings(userId: userId, goalId: goal.id, amount: amount)
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.hidden)
        }
        .confirmationDialog("Delete Goal?", isPresented: .init(
            get: { deleteConfirmGoalId != nil },
            set: { if !$0 { deleteConfirmGoalId = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let goalId = deleteConfirmGoalId {
                    HapticFeedback.warning()
                    Task { _ = await viewModel.deleteGoal(userId: userId, goalId: goalId) }
                }
                deleteConfirmGoalId = nil
            }
        } message: {
            Text("This goal will be permanently removed.")
        }
        .task {
            await viewModel.ensureLoaded(userId: userId)
        }
    }

    private var loadingState: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
            // Section header skeleton
            SkeletonView.SectionHeader()

            // Goal card skeletons with staggered appearance
            ForEach(0..<3, id: \.self) { _ in
                SkeletonView.GoalCard()
            }
        }
    }

    private var loadingFooter: some View {
        ScreenStatusBanner("Refreshing Goals", style: .info, isLoading: true)
    }

    private func errorBanner(_ message: String) -> some View {
        ScreenErrorBanner(message)
    }

    private func errorState(_ message: String) -> some View {
        ScreenErrorState(message: message) {
            HapticFeedback.light()
            await viewModel.load(userId: userId)
        }
    }

    // MARK: - Goal Card

    /// FUSION lean card: icon · name · thin bar · "to go" column. Tap
    /// unfolds deadline, pace, the saved-of-target line, and actions —
    /// your own progress deserves an unfold, not a bureaucratic page.
    private func goalCard(_ goal: SavingsGoal) -> some View {
        // Zero saved = a fresh start (neutral), not an alarm. Orange is
        // reserved for goals that have begun and stalled below 40%.
        let progressColor = goal.progress >= 0.75 ? SpendWiseColors.accentGreen
            : goal.progress >= 0.4 ? SpendWiseColors.accentBlue
            : goal.progress > 0 ? SpendWiseColors.accentOrange
            : SpendWiseColors.accentBlue
        let isExpanded = expandedGoalId == goal.id

        return GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                Button {
                    HapticFeedback.light()
                    withAnimation(SpendWiseAnimation.snappy) {
                        expandedGoalId = isExpanded ? nil : goal.id
                    }
                } label: {
                    HStack(spacing: SpendWiseSpacing.md) {
                        ZStack {
                            Circle()
                                .fill(progressColor.opacity(0.15))
                                .frame(width: 36, height: 36)
                            Image(systemName: goal.icon)
                                .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                                .foregroundStyle(progressColor)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(goal.name)
                                .font(SpendWiseFont.callout.weight(.semibold))
                                .foregroundStyle(SpendWiseColors.textPrimary)
                                .lineLimit(1)
                            BudgetProgressBar(progress: goal.progress, height: 5, tint: progressColor)
                        }

                        Spacer(minLength: SpendWiseSpacing.md)

                        MoneyStatusColumn(
                            label: goal.isCompleted ? "reached" : "to go",
                            amount: goal.isCompleted ? nil : goal.remainingAmount,
                            currencyCode: currencyCode,
                            tint: progressColor
                        )
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityHint(isExpanded ? "Hides goal details" : "Shows goal details and actions")

                if isExpanded {
                    VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                        // Percent + deadline, one quiet line.
                        HStack(spacing: 6) {
                            Text("\(Int(goal.progress * 100))% saved")
                                .foregroundStyle(progressColor)
                            if goal.isCompleted {
                                Text("· goal reached")
                                    .foregroundStyle(SpendWiseColors.accentGreen)
                            } else if let deadline = goal.deadline {
                                let daysLeft = Calendar.current.dateComponents([.day], from: Date(), to: deadline).day ?? 0
                                Text(daysLeft > 0 ? "· \(daysLeft) days left" : "· past deadline")
                                    .foregroundStyle(daysLeft < 30 ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                            }
                            Spacer(minLength: 0)
                        }
                        .font(SpendWiseFont.caption)

                        HStack {
                            Text(CurrencyFormatter.format(goal.currentSaved, currencyCode: currencyCode))
                                .font(SpendWiseFont.moneyCallout)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                            Text("of \(CurrencyFormatter.format(goal.targetAmount, currencyCode: currencyCode))")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                            Spacer()
                        }

                        if !goal.isCompleted, let perDay = goal.requiredPerDay, let perMonth = goal.requiredPerMonth {
                            HStack(spacing: 6) {
                                Image(systemName: "calendar.badge.clock")
                                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                                    .foregroundStyle(SpendWiseColors.accentOrange)
                                Text("\(CurrencyFormatter.format(perDay, currencyCode: currencyCode))/day · \(CurrencyFormatter.format(perMonth, currencyCode: currencyCode))/mo to make it")
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textSecondary)
                            }
                        }

                        HStack(spacing: SpendWiseSpacing.md) {
                            if !goal.isCompleted {
                                Button {
                                    HapticFeedback.medium()
                                    contributionGoal = goal
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "plus.circle.fill")
                                            .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                                        Text("Add Savings")
                                            .font(SpendWiseFont.caption)
                                    }
                                    .foregroundStyle(SpendWiseColors.accentBlue)
                                    .padding(.horizontal, SpendWiseSpacing.md)
                                    .padding(.vertical, SpendWiseSpacing.sm)
                                    .background(SpendWiseColors.blueSelectedSurface)
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.spendWiseTappable)
                                .accessibilityLabel("Add savings to \(goal.name)")
                            }

                            Button {
                                editingGoal = goal
                            } label: {
                                Text("Edit")
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textSecondary)
                                    .padding(.horizontal, SpendWiseSpacing.md)
                                    .padding(.vertical, SpendWiseSpacing.sm)
                                    .background(SpendWiseColors.surface)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.spendWiseTappable)
                            .accessibilityLabel("Edit \(goal.name)")

                            Spacer()

                            Button {
                                deleteConfirmGoalId = goal.id
                            } label: {
                                Image(systemName: "trash")
                                    .font(SpendWiseFont.scaled(size: 13, weight: .medium))
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                            }
                            .buttonStyle(.spendWiseTappable)
                            .accessibilityLabel("Delete \(goal.name)")
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(goal.name), \(Int(goal.progress * 100)) percent complete, \(CurrencyFormatter.format(goal.remainingAmount, currencyCode: currencyCode)) to go")
    }

    // MARK: - Empty State

    /// The tab's one statement, in the app's centered grammar: how much
    /// of the dream is already real.
    @ViewBuilder
    private var goalsHero: some View {
        let active = viewModel.goals.filter { $0.isActive }
        if !active.isEmpty {
            let saved = active.reduce(Decimal.zero) { $0 + $1.currentSaved }
            let target = active.reduce(Decimal.zero) { $0 + $1.targetAmount }
            let completed = active.filter(\.isCompleted).count

            VStack(spacing: 6) {
                Text("SAVED SO FAR")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .tracking(1.2)

                Text(CurrencyFormatter.format(saved, currencyCode: currencyCode))
                    .font(SpendWiseFont.heroAmountCompact)
                    .foregroundStyle(SpendWiseColors.accentGreen)
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                Text(completed > 0
                     ? "of \(CurrencyFormatter.format(target, currencyCode: currencyCode)) · \(completed) goal\(completed == 1 ? "" : "s") reached"
                     : "of \(CurrencyFormatter.format(target, currencyCode: currencyCode)) across \(active.count) goal\(active.count == 1 ? "" : "s")")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SpendWiseSpacing.md)
            .accessibilityElement(children: .combine)
        }
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "target",
            title: "No savings goals yet",
            message: "Create a goal to start saving toward something meaningful.",
            action: .init(title: "Add Goal", icon: "plus") {
                HapticFeedback.medium()
                showAddSheet = true
            }
        )
    }

}
#endif
