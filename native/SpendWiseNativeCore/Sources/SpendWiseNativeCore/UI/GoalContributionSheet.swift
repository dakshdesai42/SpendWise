#if canImport(SwiftUI)
import SwiftUI

// Contribution sheet in the money-entry family: hero amount + in-app
// keypad with quick math ("2000+500"), pinned action dock, and a live
// preview of where the goal lands after this contribution.
public struct GoalContributionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var engine = AmountKeypadEngine()
    @State private var showKeypad = true
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private let goal: SavingsGoal
    private let currencyCode: String
    private let onAdd: (Decimal) async -> Bool

    public init(
        goal: SavingsGoal,
        currencyCode: String,
        initialAmount: Decimal? = nil,
        onAdd: @escaping (Decimal) async -> Bool
    ) {
        self.goal = goal
        self.currencyCode = currencyCode
        self.onAdd = onAdd
        if let initialAmount, initialAmount > 0 {
            _engine = State(initialValue: AmountKeypadEngine(amount: initialAmount))
        }
    }

    private var progressColor: Color {
        goal.progress >= 0.75 ? SpendWiseColors.accentGreen
            : goal.progress >= 0.4 ? SpendWiseColors.accentBlue
            : SpendWiseColors.accentOrange
    }

    /// Where the ring lands if this contribution saves.
    private var projectedProgress: Double {
        guard goal.targetAmount > 0, let amount = engine.amount else { return goal.progress }
        let projected = (goal.currentSaved + amount) / goal.targetAmount
        return min((projected as NSDecimalNumber).doubleValue, 1)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Drag indicator
            Capsule()
                .fill(Color.white.opacity(0.2))
                .frame(width: 36, height: 4)
                .padding(.top, SpendWiseSpacing.md)
                .padding(.bottom, SpendWiseSpacing.lg)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: SpendWiseSpacing.lg) {
                    headerSection
                    progressRing
                    amountSummary
                    KeypadHeroAmount(
                        engine: engine,
                        currencyCode: currencyCode,
                        accent: SpendWiseColors.accentGreen,
                        keypadVisible: showKeypad
                    ) {
                        withAnimation(SpendWiseAnimation.standard) { showKeypad.toggle() }
                    }
                    quickAmounts
                    if let errorMessage {
                        Text(errorMessage)
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.accentRed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.bottom, SpendWiseSpacing.lg)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MoneySheetDock(
                accent: SpendWiseColors.accentGreen,
                keypadVisible: showKeypad,
                onKey: { key in
                    HapticFeedback.light()
                    if engine.handle(key) {
                        withAnimation(SpendWiseAnimation.standard) { showKeypad = false }
                    }
                }
            ) {
                addButton
            }
        }
        .spendWiseScreenBackground()
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            ZStack {
                Circle()
                    .fill(progressColor.opacity(0.15))
                    .frame(width: 44, height: 44)
                Image(systemName: goal.icon)
                    .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                    .foregroundStyle(progressColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(goal.name)
                    .font(SpendWiseFont.headline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text("Add savings")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(SpendWiseFont.scaled(size: 14, weight: .bold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .frame(width: 32, height: 32)
                    .background(SpendWiseColors.surface)
                    .clipShape(Circle())
                    .minTouchTarget()
            }
            .buttonStyle(.spendWiseTappable)
        }
    }

    // MARK: - Progress Ring
    //
    // Two arcs: solid = saved today, soft = where this contribution lands.

    private var progressRing: some View {
        ZStack {
            Circle()
                .stroke(SpendWiseColors.progressTrack, lineWidth: 10)
                .frame(width: 110, height: 110)

            // Projection preview — fills ahead of the solid arc.
            Circle()
                .trim(from: 0, to: projectedProgress)
                .stroke(progressColor.opacity(0.35), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .frame(width: 110, height: 110)
                .rotationEffect(.degrees(-90))
                .animation(SpendWiseAnimation.snappy, value: projectedProgress)

            Circle()
                .trim(from: 0, to: goal.progress)
                .stroke(progressColor, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .frame(width: 110, height: 110)
                .rotationEffect(.degrees(-90))

            VStack(spacing: 2) {
                Text("\(Int((engine.amount == nil ? goal.progress : projectedProgress) * 100))%")
                    .font(SpendWiseFont.sectionAmount)
                    .foregroundStyle(progressColor)
                    .contentTransition(.numericText())
                Text(engine.amount == nil ? "saved" : "after this")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .animation(SpendWiseAnimation.quick, value: projectedProgress)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            engine.amount == nil
                ? "\(Int(goal.progress * 100)) percent saved"
                : "After this contribution: \(Int(projectedProgress * 100)) percent saved"
        )
    }

    // MARK: - Amount Summary

    private var amountSummary: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Saved")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text(CurrencyFormatter.format(goal.currentSaved, currencyCode: currencyCode))
                    .font(SpendWiseFont.moneyCallout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
            }

            Spacer()

            VStack(spacing: 2) {
                Text("Target")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text(CurrencyFormatter.format(goal.targetAmount, currencyCode: currencyCode))
                    .font(SpendWiseFont.moneyCallout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("To go")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text(CurrencyFormatter.format(goal.remainingAmount, currencyCode: currencyCode))
                    .font(SpendWiseFont.moneyCallout)
                    .foregroundStyle(progressColor)
            }
        }
        .padding(SpendWiseSpacing.lg)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
    }

    // MARK: - Quick Amounts

    private var quickAmounts: some View {
        let amounts: [Decimal] = [10, 25, 50, 100]
        let remaining = goal.remainingAmount

        return HStack(spacing: SpendWiseSpacing.sm) {
            ForEach(amounts.filter { $0 <= remaining || remaining <= 0 }, id: \.self) { amount in
                quickAmountButton(amount)
            }
            if remaining > 0, !amounts.contains(remaining) {
                quickAmountButton(remaining, label: "All")
            }
        }
    }

    private func quickAmountButton(_ amount: Decimal, label: String? = nil) -> some View {
        Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.quick) {
                engine.setAmount(amount)
            }
        } label: {
            Text(label ?? CurrencyFormatter.format(amount, currencyCode: currencyCode))
                .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                .foregroundStyle(SpendWiseColors.accentGreen)
                .padding(.horizontal, SpendWiseSpacing.md)
                .padding(.vertical, SpendWiseSpacing.sm)
                .background(SpendWiseColors.accentGreen.opacity(0.1))
                .clipShape(Capsule())
        }
        .buttonStyle(.spendWiseTappable)
    }

    // MARK: - Add Button

    private var addButton: some View {
        PrimaryButton("Add Savings", isLoading: isSubmitting, isEnabled: engine.amount != nil) {
            engine.collapse()
            guard let amount = engine.amount else { return }
            errorMessage = nil
            Task {
                isSubmitting = true
                defer { isSubmitting = false }
                let success = await onAdd(amount)
                if success {
                    HapticFeedback.success()
                    dismiss()
                } else {
                    HapticFeedback.error()
                    errorMessage = "That contribution did not save. Check the amount and try again."
                }
            }
        }
    }
}
#endif
