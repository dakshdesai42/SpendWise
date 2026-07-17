#if canImport(SwiftUI)
import SwiftUI

// MARK: - SummaryBand
//
// The hero header shared across data-heavy screens (Expenses, Bills, Heatmap,
// and anywhere else that needs a "here's the state of this screen" top line).
//
// Structure mirrors the Dashboard hero exactly — open and centered, no card
// chrome: uppercase tertiary caption, big rounded amount, then a single
// caption row of secondary metrics separated by dots. Screens read as
// siblings of Home instead of introducing a one-off gradient card (the
// previous design, which stuck out as the only gradient surface in the app).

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

    /// `accentTint` is kept for source compatibility with existing call sites
    /// but no longer paints anything — the open hero carries identity through
    /// the amount tint instead of a background wash.
    public init(
        primary: Metric,
        secondary: [Metric] = [],
        accentTint: Color = SpendWiseColors.accentBlue
    ) {
        self.primary = primary
        self.secondary = Array(secondary.prefix(2))
    }

    public var body: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            // Caption + amount: same recipe as the Dashboard hero.
            Text(primary.label)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .textCase(.uppercase)
                .tracking(1)

            Text(primary.value)
                .font(SpendWiseFont.heroAmountCompact)
                .foregroundStyle(primary.tint)
                .contentTransition(.numericText())
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .accessibilityLabel("\(primary.label): \(primary.value)")

            // Secondary metrics: one quiet caption row, dot-separated,
            // mirroring the Dashboard's metadata line under its hero amount.
            if !secondary.isEmpty {
                HStack(spacing: SpendWiseSpacing.sm) {
                    ForEach(Array(secondary.enumerated()), id: \.offset) { index, metric in
                        if index > 0 {
                            Text("·")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                        Text("\(metric.value) \(metric.label.lowercased())")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(secondaryColor(for: metric))
                            .lineLimit(1)
                            .accessibilityLabel("\(metric.label): \(metric.value)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.lg)
    }

    /// Untinted metrics read as quiet metadata (tertiary, like Dashboard's
    /// transaction count); explicitly tinted ones (income green, overspend
    /// red) keep their color.
    private func secondaryColor(for metric: Metric) -> Color {
        metric.tint == SpendWiseColors.textPrimary ? SpendWiseColors.textTertiary : metric.tint
    }
}
#endif
