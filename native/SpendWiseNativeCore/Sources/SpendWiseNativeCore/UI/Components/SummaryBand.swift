#if canImport(SwiftUI)
import SwiftUI

// MARK: - SummaryBand
//
// The hero header shared across data-heavy screens (Expenses, Bills, Heatmap,
// and anywhere else that needs a "here's the state of this screen" top line).
//
// Structure:
//   - One primary metric (large rounded amount, label above)
//   - Up to two secondary metrics aligned right
//   - Optional trailing label tint on each metric (e.g. red for overspend)
//
// Why this exists: before this component, Dashboard and Budget had big heroes
// but Expenses / Bills / Heatmap had none, and the app felt uneven when
// tabbing between screens. A SummaryBand lets those screens declare
// "this is what you're looking at" without inventing new typography.

public struct SummaryBand: View {
    public struct Metric {
        public let label: String
        public let value: String
        public let tint: Color

        public init(label: String, value: String, tint: Color = SpendWiseColors.textPrimary) {
            self.label = label
            self.value = value
            self.tint = tint
        }
    }

    private let primary: Metric
    private let secondary: [Metric]
    private let accentTint: Color

    public init(
        primary: Metric,
        secondary: [Metric] = [],
        accentTint: Color = SpendWiseColors.accentBlue
    ) {
        self.primary = primary
        self.secondary = Array(secondary.prefix(2))
        self.accentTint = accentTint
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text(primary.label.uppercased())
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .tracking(0.6)
                Text(primary.value)
                    .font(SpendWiseFont.heroAmountCompact)
                    .foregroundStyle(primary.tint)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .accessibilityLabel("\(primary.label): \(primary.value)")
            }

            if !secondary.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(secondary.enumerated()), id: \.offset) { index, metric in
                        if index > 0 {
                            Rectangle()
                                .fill(SpendWiseColors.surfaceBorder)
                                .frame(width: 1, height: 28)
                                .padding(.horizontal, SpendWiseSpacing.md)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(metric.label.uppercased())
                                .font(SpendWiseFont.label)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                                .tracking(0.6)
                            Text(metric.value)
                                .font(SpendWiseFont.callout)
                                .foregroundStyle(metric.tint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(metric.label): \(metric.value)")
                    }
                }
            }
        }
        .padding(SpendWiseSpacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Custom accent-tinted gradient fill (not a generic elevation) — still
        // uses the `.base` stroke token so borders stay consistent with plain
        // GlassCards.
        .background(
            LinearGradient(
                colors: [
                    accentTint.opacity(0.14),
                    SpendWiseColors.surface
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous)
                .strokeBorder(SpendWiseElevation.base.stroke, lineWidth: 1)
        )
    }
}
#endif
