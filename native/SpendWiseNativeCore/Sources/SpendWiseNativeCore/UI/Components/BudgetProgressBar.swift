#if canImport(SwiftUI)
import SwiftUI

public struct BudgetProgressBar: View {
    private let progress: Double
    private let height: CGFloat
    private let showLabel: Bool

    public init(progress: Double, height: CGFloat = 6, showLabel: Bool = false) {
        self.progress = progress
        self.height = height
        self.showLabel = showLabel
    }

    private var clampedProgress: Double {
        min(max(progress, 0), 1)
    }

    private var barColor: Color {
        SpendWiseColors.budgetColor(progress: progress)
    }

    public var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(height: height)

                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(barColor)
                        .frame(width: geometry.size.width * clampedProgress, height: height)
                        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: clampedProgress)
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
