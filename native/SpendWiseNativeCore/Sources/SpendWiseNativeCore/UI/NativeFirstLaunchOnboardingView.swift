#if canImport(SwiftUI)
import SwiftUI

public struct NativeFirstLaunchOnboardingView: View {
    private let state: FirstLaunchOnboardingState
    private let onSelectStep: (FirstLaunchOnboardingStep) -> Void
    private let onFinish: () -> Void
    private let onSkip: () -> Void

    public init(
        state: FirstLaunchOnboardingState,
        onSelectStep: @escaping (FirstLaunchOnboardingStep) -> Void,
        onFinish: @escaping () -> Void,
        onSkip: @escaping () -> Void
    ) {
        self.state = state
        self.onSelectStep = onSelectStep
        self.onFinish = onFinish
        self.onSkip = onSkip
    }

    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    header
                    progressCard
                    checklist
                    footerAction
                }
                .padding(SpendWiseSpacing.xl)
            }
            .background(SpendWiseColors.background.ignoresSafeArea())
            .navigationTitle("Get Started")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Later") { onSkip() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text("Your first four moves")
                .font(SpendWiseFont.title)
                .foregroundStyle(SpendWiseColors.textPrimary)
            Text("Set the basics once, then SpendWise can start showing useful budget and bill context.")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, SpendWiseSpacing.sm)
    }

    private var progressCard: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Setup progress")
                            .font(SpendWiseFont.subheadline)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text("\(state.completedSteps) of \(state.totalSteps) complete")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                    Spacer()
                    Text("\(Int(progress * 100))%")
                        .font(SpendWiseFont.sectionAmount)
                        .foregroundStyle(SpendWiseColors.accentGreen)
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(SpendWiseColors.surfaceActive)
                        Capsule()
                            .fill(SpendWiseColors.accentGreen)
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 8)
                .accessibilityLabel("Setup progress \(state.completedSteps) of \(state.totalSteps)")

                if let next = state.nextStep {
                    Text("Next: \(next.title)")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                } else {
                    Text("SpendWise is ready for day-to-day use.")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.accentGreen)
                }
            }
        }
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            ForEach(FirstLaunchOnboardingStep.allCases) { step in
                stepRow(step)
            }
        }
    }

    private func stepRow(_ step: FirstLaunchOnboardingStep) -> some View {
        let isComplete = state.isComplete(step)

        return GlassCard(cornerRadius: SpendWiseRadius.md, padding: SpendWiseSpacing.lg) {
            HStack(spacing: SpendWiseSpacing.md) {
                ZStack {
                    Circle()
                        .fill((isComplete ? SpendWiseColors.accentGreen : SpendWiseColors.accentBlue).opacity(0.15))
                        .frame(width: 42, height: 42)
                    Image(systemName: isComplete ? "checkmark.circle.fill" : step.icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isComplete ? SpendWiseColors.accentGreen : SpendWiseColors.accentBlue)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(step.title)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text(detailText(for: step))
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: SpendWiseSpacing.sm)

                Button {
                    HapticFeedback.light()
                    onSelectStep(step)
                } label: {
                    Text(isComplete ? "View" : step.actionTitle)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(isComplete ? SpendWiseColors.surfaceActive : SpendWiseColors.accentBlue)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var footerAction: some View {
        Button {
            HapticFeedback.medium()
            if state.isComplete {
                onFinish()
            } else if let next = state.nextStep {
                onSelectStep(next)
            }
        } label: {
            Text(state.isComplete ? "Finish Setup" : "Continue Setup")
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(SpendWiseColors.accentBlue)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var progress: CGFloat {
        guard state.totalSteps > 0 else { return 0 }
        return CGFloat(state.completedSteps) / CGFloat(state.totalSteps)
    }

    private func detailText(for step: FirstLaunchOnboardingStep) -> String {
        if state.isComplete(step) {
            switch step {
            case .currency:
                return "Currency is set to \(state.currencyCode)."
            case .budget:
                return "A monthly budget is active."
            case .firstExpense:
                return "Your activity has started."
            case .recurringBill:
                return "At least one recurring bill is tracked."
            }
        }
        return step.subtitle
    }
}
#endif
