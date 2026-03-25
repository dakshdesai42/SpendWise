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
            VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                HStack {
                    Text("Savings Goals")
                        .font(SpendWiseFont.title)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Spacer()
                }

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
        .background(SpendWiseColors.background.ignoresSafeArea())
        .overlay(alignment: .bottomTrailing) {
            addGoalButton
        }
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
        VStack(spacing: SpendWiseSpacing.md) {
            ForEach(0..<3, id: \.self) { _ in
                SkeletonView.GoalCard()
            }
        }
    }

    private var loadingFooter: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            ProgressView()
                .controlSize(.small)
                .tint(SpendWiseColors.accentBlue)
            Text("Refreshing goals…")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
        }
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, SpendWiseSpacing.sm)
        .background(SpendWiseColors.surfaceHover)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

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

    private func errorState(_ message: String) -> some View {
        VStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(SpendWiseColors.accentOrange)
            Text("Couldn't load goals")
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)
            Text(message)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)
            Button("Try Again") {
                HapticFeedback.light()
                Task { await viewModel.load(userId: userId) }
            }
            .font(SpendWiseFont.callout)
            .foregroundStyle(.white)
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, SpendWiseSpacing.sm)
            .background(SpendWiseColors.accentBlue)
            .clipShape(Capsule())
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.xxxl)
    }

    // MARK: - Goal Card

    private func goalCard(_ goal: SavingsGoal) -> some View {
        let progressColor = goal.progress >= 0.75 ? SpendWiseColors.accentGreen : goal.progress >= 0.4 ? SpendWiseColors.accentBlue : SpendWiseColors.accentOrange

        return GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                // Header
                HStack(spacing: SpendWiseSpacing.md) {
                    ZStack {
                        Circle()
                            .fill(progressColor.opacity(0.15))
                            .frame(width: 40, height: 40)
                        Image(systemName: goal.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(progressColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(goal.name)
                            .font(SpendWiseFont.headline)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        if goal.isCompleted {
                            Text("Goal reached!")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.accentGreen)
                        } else if let deadline = goal.deadline {
                            let daysLeft = Calendar.current.dateComponents([.day], from: Date(), to: deadline).day ?? 0
                            Text(daysLeft > 0 ? "\(daysLeft) days left" : "Past deadline")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(daysLeft < 30 ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                        }
                    }

                    Spacer()

                    Text("\(Int(goal.progress * 100))%")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(progressColor)
                }

                // Progress bar
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(progressColor)
                            .frame(width: geometry.size.width * goal.progress)
                    }
                }
                .frame(height: 8)

                // Amount details
                HStack {
                    Text(CurrencyFormatter.format(goal.currentSaved, currencyCode: currencyCode))
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text("of \(CurrencyFormatter.format(goal.targetAmount, currencyCode: currencyCode))")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    Spacer()
                    Text("\(CurrencyFormatter.format(goal.remainingAmount, currencyCode: currencyCode)) to go")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }

                // Savings pace (when deadline is set)
                if !goal.isCompleted, let perDay = goal.requiredPerDay, let perMonth = goal.requiredPerMonth {
                    HStack(spacing: 0) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.accentOrange)
                            .padding(.trailing, SpendWiseSpacing.sm)
                        Text("\(CurrencyFormatter.format(perDay, currencyCode: currencyCode))/day")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                        Text("  ·  ")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        Text("\(CurrencyFormatter.format(perMonth, currencyCode: currencyCode))/mo")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                    .padding(.horizontal, SpendWiseSpacing.md)
                    .padding(.vertical, SpendWiseSpacing.sm)
                    .background(SpendWiseColors.accentOrange.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                }

                // Actions
                HStack(spacing: SpendWiseSpacing.md) {
                    if !goal.isCompleted {
                        Button {
                            HapticFeedback.medium()
                            contributionGoal = goal
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                Text("Add Savings")
                                    .font(SpendWiseFont.caption)
                            }
                            .foregroundStyle(SpendWiseColors.accentBlue)
                            .padding(.horizontal, SpendWiseSpacing.md)
                            .padding(.vertical, SpendWiseSpacing.sm)
                            .background(SpendWiseColors.accentBlue.opacity(0.1))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add savings to \(goal.name)")
                        .accessibilityHint("Opens a sheet to contribute toward this goal")
                    }

                    Button {
                        editingGoal = goal
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "pencil")
                                .font(.system(size: 14, weight: .semibold))
                            Text("Edit")
                                .font(SpendWiseFont.caption)
                        }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .padding(.horizontal, SpendWiseSpacing.md)
                        .padding(.vertical, SpendWiseSpacing.sm)
                        .background(SpendWiseColors.surface)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit \(goal.name)")

                    Spacer()

                    Button {
                        deleteConfirmGoalId = goal.id
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete \(goal.name)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(goal.name), \(Int(goal.progress * 100)) percent complete, \(CurrencyFormatter.format(goal.currentSaved, currencyCode: currencyCode)) of \(CurrencyFormatter.format(goal.targetAmount, currencyCode: currencyCode)), \(CurrencyFormatter.format(goal.remainingAmount, currencyCode: currencyCode)) to go")
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            Image(systemName: "target")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text("No savings goals yet")
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textSecondary)
            Text("Create a goal to start saving toward something meaningful.")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    // MARK: - FAB

    private var addGoalButton: some View {
        Button {
            HapticFeedback.medium()
            showAddSheet = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .glassEffect(.regular.tint(.blue), in: .circle)
        }
        .contentShape(Circle())
        .buttonStyle(.plain)
        .accessibilityLabel("Add savings goal")
        .padding(.trailing, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.xxl)
    }
}
#endif
