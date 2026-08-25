#if canImport(SwiftUI)
import SwiftUI

public struct BudgetProgressBar: View {
    private let progress: Double
    private let height: CGFloat
    private let showLabel: Bool
    private let tint: Color?

    /// - Parameter tint: Overrides the budget red/orange/green semantic color.
    ///   Pass a tint when the bar tracks something other than budget burn
    ///   (goal progress, setup completion, etc.).
    public init(progress: Double, height: CGFloat = 6, showLabel: Bool = false, tint: Color? = nil) {
        self.progress = progress
        self.height = height
        self.showLabel = showLabel
        self.tint = tint
    }

    private var clampedProgress: Double {
        progress.sanitizedFraction
    }

    private var barColor: Color {
        tint ?? SpendWiseColors.budgetColor(progress: progress)
    }

    public var body: some View {
        content
            // A bar is pure geometry: with no value, VoiceOver announces
            // nothing at all, so budget burn and goal progress were invisible
            // to a screen reader even though the number exists.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Progress")
            .accessibilityValue(Text(clampedProgress, format: .percent.precision(.fractionLength(0))))
    }

    private var content: some View {
        VStack(spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(SpendWiseColors.progressTrack)
                        .frame(height: height)

                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(barColor)
                        .frame(width: geometry.size.width * clampedProgress, height: height)
                        .animation(SpendWiseAnimation.springSlow, value: clampedProgress)
                }
            }
            .frame(height: height)

            if showLabel {
                HStack {
                    Text(statusLabel)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(barColor)
                    Spacer()
                    Text("\(Int(clampedProgress * 100))%")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
        }
    }

    private var statusLabel: String {
        if progress < 0.7 { return "On Track" }
        if progress < 0.9 { return "Watch It" }
        if progress < 1.0 { return "Almost There" }
        return "Over Budget"
    }
}
#endif
