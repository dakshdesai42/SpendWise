#if canImport(SwiftUI)
import SwiftUI

public struct GoalContributionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private let goal: SavingsGoal
    private let currencyCode: String
    private let onAdd: (Decimal) async -> Bool

    public init(
        goal: SavingsGoal,
        currencyCode: String,
        onAdd: @escaping (Decimal) async -> Bool
    ) {
        self.goal = goal
        self.currencyCode = currencyCode
        self.onAdd = onAdd
    }

    private var progressColor: Color {
        goal.progress >= 0.75 ? SpendWiseColors.accentGreen
            : goal.progress >= 0.4 ? SpendWiseColors.accentBlue
            : SpendWiseColors.accentOrange
    }

    private var parsedAmount: Decimal? {
        let cleaned = amountText.replacingOccurrences(of: ",", with: "")
        guard let value = Decimal(string: cleaned), value > 0 else { return nil }
        return value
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
                VStack(spacing: SpendWiseSpacing.xl) {
                    headerSection
                    progressRing
                    amountSummary
                    amountEntry
                    quickAmounts
                    if let errorMessage {
                        Text(errorMessage)
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.accentRed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    addButton
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.bottom, 40)
            }
        }
        .background(SpendWiseColors.background.ignoresSafeArea())
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            ZStack {
                Circle()
                    .fill(progressColor.opacity(0.15))
                    .frame(width: 44, height: 44)
                Image(systemName: goal.icon)
                    .font(.system(size: 18, weight: .semibold))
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
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .frame(width: 32, height: 32)
                    .background(SpendWiseColors.surface)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Progress Ring

    private var progressRing: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.06), lineWidth: 10)
                .frame(width: 120, height: 120)

            Circle()
                .trim(from: 0, to: goal.progress)
                .stroke(progressColor, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .frame(width: 120, height: 120)
                .rotationEffect(.degrees(-90))

            VStack(spacing: 2) {
                Text("\(Int(goal.progress * 100))%")
                    .font(SpendWiseFont.sectionAmount)
                    .foregroundStyle(progressColor)
                Text("saved")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    // MARK: - Amount Summary

    private var amountSummary: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Saved")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text(CurrencyFormatter.format(goal.currentSaved, currencyCode: currencyCode))
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
            }

            Spacer()

            VStack(spacing: 2) {
                Text("Target")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text(CurrencyFormatter.format(goal.targetAmount, currencyCode: currencyCode))
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("To go")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text(CurrencyFormatter.format(goal.remainingAmount, currencyCode: currencyCode))
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(progressColor)
            }
        }
        .padding(SpendWiseSpacing.lg)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
    }

    // MARK: - Amount Entry

    private var amountEntry: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text("AMOUNT")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            HStack(spacing: SpendWiseSpacing.sm) {
                Text(CurrencyFormatter.symbol(for: currencyCode))
                    .font(SpendWiseFont.sectionAmount)
                    .foregroundStyle(SpendWiseColors.textTertiary)

                TextField("0", text: $amountText)
                    .font(SpendWiseFont.heroAmountCompact)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .tint(SpendWiseColors.accentBlue)
                    .accessibilityLabel("Contribution amount in \(currencyCode)")
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, SpendWiseSpacing.md)
            .background(SpendWiseColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous)
                    .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 1)
            )
        }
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
            amountText = "\(amount)"
        } label: {
            Text(label ?? CurrencyFormatter.format(amount, currencyCode: currencyCode))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SpendWiseColors.accentBlue)
                .padding(.horizontal, SpendWiseSpacing.md)
                .padding(.vertical, SpendWiseSpacing.sm)
                .background(SpendWiseColors.accentBlue.opacity(0.1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Add Button

    private var addButton: some View {
        Button {
            HapticFeedback.medium()
            guard let amount = parsedAmount else { return }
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
                    errorMessage = "Failed to add savings. Please try again."
                }
            }
        } label: {
            HStack(spacing: 8) {
                if isSubmitting {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                }
                Text("Add Savings")
                    .font(SpendWiseFont.subheadline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .glassEffect(.regular.tint(.blue).interactive(), in: .rect(cornerRadius: SpendWiseRadius.lg))
        }
        .buttonStyle(.plain)
        .disabled(parsedAmount == nil || isSubmitting)
        .opacity(parsedAmount == nil ? 0.5 : 1)
    }
}
#endif
