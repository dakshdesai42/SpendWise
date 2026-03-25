#if canImport(SwiftUI)
import SwiftUI

// MARK: - Shimmer Modifier

/// Adds an animated shimmer gradient sweep over any view.
public struct ShimmerModifier: ViewModifier {
    @State private var phase: CGFloat = -1

    public func body(content: Content) -> some View {
        content
            .overlay(
                LinearGradient(
                    colors: [
                        .clear,
                        Color.white.opacity(0.08),
                        Color.white.opacity(0.15),
                        Color.white.opacity(0.08),
                        .clear,
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .scaleEffect(x: 2, y: 1)
                .offset(x: phase * 300)
                .clipped()
            )
            .onAppear {
                withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                    phase = 1
                }
            }
    }
}

public extension View {
    func shimmer() -> some View {
        modifier(ShimmerModifier())
    }
}

// MARK: - Skeleton Building Blocks

public enum SkeletonView {

    /// A rounded placeholder bar (e.g. text line, amount label).
    public struct Bar: View {
        let width: CGFloat?
        let height: CGFloat

        public init(width: CGFloat? = nil, height: CGFloat = 14) {
            self.width = width
            self.height = height
        }

        public var body: some View {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(SpendWiseColors.surface)
                .frame(width: width, height: height)
                .shimmer()
        }
    }

    /// A circular placeholder (e.g. category icon, avatar).
    public struct CirclePlaceholder: View {
        let size: CGFloat

        public init(size: CGFloat = 40) {
            self.size = size
        }

        public var body: some View {
            Circle()
                .fill(SpendWiseColors.surface)
                .frame(width: size, height: size)
                .shimmer()
        }
    }

    /// A card-shaped placeholder.
    public struct Card: View {
        let height: CGFloat
        let cornerRadius: CGFloat

        public init(height: CGFloat = 96, cornerRadius: CGFloat = SpendWiseRadius.lg) {
            self.height = height
            self.cornerRadius = cornerRadius
        }

        public var body: some View {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(SpendWiseColors.surface)
                .frame(height: height)
                .shimmer()
        }
    }

    /// An expense-row shaped skeleton (circle + two text bars + amount).
    public struct ExpenseRow: View {
        public init() {}

        public var body: some View {
            HStack(spacing: SpendWiseSpacing.md) {
                CirclePlaceholder(size: 40)

                VStack(alignment: .leading, spacing: 6) {
                    Bar(width: 120, height: 14)
                    Bar(width: 80, height: 11)
                }

                Spacer()

                Bar(width: 60, height: 16)
            }
            .padding(.vertical, SpendWiseSpacing.md)
            .padding(.horizontal, SpendWiseSpacing.lg)
            .background(SpendWiseColors.surface.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
    }

    /// A budget-category row skeleton (bar + progress bar + amount).
    public struct BudgetRow: View {
        public init() {}

        public var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Bar(width: 100, height: 14)
                    Spacer()
                    Bar(width: 70, height: 14)
                }
                Bar(height: 8)
            }
            .padding(SpendWiseSpacing.md)
            .background(SpendWiseColors.surface.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
    }

    /// A goal-card skeleton (icon + name + progress bar + amounts).
    public struct GoalCard: View {
        public init() {}

        public var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    CirclePlaceholder(size: 36)
                    Bar(width: 130, height: 16)
                    Spacer()
                    Bar(width: 50, height: 14)
                }
                Bar(height: 8)
                HStack {
                    Bar(width: 80, height: 12)
                    Spacer()
                    Bar(width: 80, height: 12)
                }
            }
            .padding(SpendWiseSpacing.lg)
            .background(SpendWiseColors.surface.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        }
    }
}
#endif
