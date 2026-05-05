#if canImport(SwiftUI)
import SwiftUI

// MARK: - MonthNavigator
//
// Reusable month-picker used on Dashboard / Expenses / Budget / Bills / Heatmap.
// Each screen previously reimplemented this with slightly different paddings
// and icon sizes — this is the single source of truth.
//
// Usage:
//   MonthNavigator(
//       monthKey: viewModel.month,
//       isAtCurrentMonth: isCurrentMonth,
//       onPrevious: { ... },
//       onNext: { ... }
//   )

public struct MonthNavigator: View {
    public enum Style {
        /// Dashboard-style pill with capsule background. Small chevrons, 44×44 tap targets.
        case pill
        /// Expenses/Budget-style with glass-effect circular buttons and large title centered.
        case spread
    }

    private static let monthYearFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"; return f
    }()

    private let monthKey: String
    private let isAtCurrentMonth: Bool
    private let style: Style
    private let onPrevious: () -> Void
    private let onNext: () -> Void

    public init(
        monthKey: String,
        isAtCurrentMonth: Bool,
        style: Style = .pill,
        onPrevious: @escaping () -> Void,
        onNext: @escaping () -> Void
    ) {
        self.monthKey = monthKey
        self.isAtCurrentMonth = isAtCurrentMonth
        self.style = style
        self.onPrevious = onPrevious
        self.onNext = onNext
    }

    public var body: some View {
        switch style {
        case .pill: pill
        case .spread: spread
        }
    }

    private var displayLabel: String {
        guard let date = MonthKeyNavigator.date(from: monthKey) else {
            return Self.monthYearFormatter.string(from: Date())
        }
        return Self.monthYearFormatter.string(from: date)
    }

    private var pill: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            Button {
                HapticFeedback.selection()
                onPrevious()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous month")

            Text(displayLabel)
                .font(.system(.headline, design: .rounded).weight(.semibold))
                .foregroundStyle(SpendWiseColors.textPrimary)
                .contentTransition(.numericText())
                .frame(minWidth: 148)
                .accessibilityLabel("Currently viewing \(displayLabel)")

            Button {
                HapticFeedback.selection()
                onNext()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isAtCurrentMonth ? SpendWiseColors.textTertiary.opacity(0.4) : SpendWiseColors.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isAtCurrentMonth)
            .accessibilityLabel("Next month")
            .accessibilityHint(isAtCurrentMonth ? "Already showing the current month" : "Shows next month")
        }
        .padding(.horizontal, SpendWiseSpacing.sm)
        .padding(.vertical, 2)
        .background(SpendWiseColors.background)
        .clipShape(Capsule())
    }

    private var spread: some View {
        HStack {
            Button {
                HapticFeedback.selection()
                onPrevious()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous month")

            Spacer()

            Text(displayLabel)
                .font(SpendWiseFont.title2)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .contentTransition(.numericText())
                .animation(SpendWiseAnimation.spring, value: monthKey)
                .accessibilityLabel("Currently viewing \(displayLabel)")

            Spacer()

            Button {
                HapticFeedback.selection()
                onNext()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isAtCurrentMonth ? SpendWiseColors.textTertiary : SpendWiseColors.textSecondary)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(isAtCurrentMonth)
            .accessibilityLabel("Next month")
            .accessibilityHint(isAtCurrentMonth ? "Already showing the current month" : "Shows next month")
        }
    }
}
#endif
