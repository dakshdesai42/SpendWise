#if canImport(SwiftUI)
import SwiftUI

// MARK: - Skeleton Building Blocks
//
// The animated shimmer sweep was removed — skeleton placeholders are now plain
// static blocks. Reason: the continuously-animating gradient ran on every
// placeholder in the dashboard scaffold, which made the initial load *feel*
// slower even when the data had arrived. Static placeholders are cheaper and
// perceptually calmer.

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
            RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                .fill(SpendWiseColors.surface)
                .frame(width: width, height: height)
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

    // MARK: - Dashboard Skeletons

    /// Hero section skeleton with avatar, greeting, and large amount.
    public struct DashboardHero: View {
        public init() {}

        public var body: some View {
            VStack(spacing: SpendWiseSpacing.lg) {
                // Avatar + greeting
                HStack(spacing: SpendWiseSpacing.md) {
                    CirclePlaceholder(size: 48)
                    VStack(alignment: .leading, spacing: 6) {
                        Bar(width: 100, height: 12)
                        Bar(width: 150, height: 16)
                    }
                    Spacer()
                }

                // Large amount placeholder
                VStack(spacing: 8) {
                    Bar(width: 80, height: 12)
                    Bar(width: 160, height: 32)
                }

                // Metadata row
                HStack {
                    Bar(width: 70, height: 11)
                    Spacer()
                    Bar(width: 70, height: 11)
                    Spacer()
                    Bar(width: 70, height: 11)
                }
            }
            .padding(SpendWiseSpacing.lg)
        }
    }

    /// Budget progress card skeleton.
    public struct BudgetProgressCard: View {
        public init() {}

        public var body: some View {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                HStack {
                    Bar(width: 80, height: 14)
                    Spacer()
                    Bar(width: 60, height: 14)
                }
                Bar(height: 10)
                HStack {
                    Bar(width: 100, height: 12)
                    Spacer()
                    Bar(width: 80, height: 12)
                }
            }
            .padding(SpendWiseSpacing.lg)
            .background(SpendWiseColors.surface.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        }
    }

    /// A summary stat card skeleton (like "Due This Week", "Monthly Total").
    public struct StatCard: View {
        public init() {}

        public var body: some View {
            VStack(spacing: 8) {
                Bar(width: 70, height: 11)
                Bar(width: 50, height: 18)
            }
            .frame(maxWidth: .infinity)
            .padding(SpendWiseSpacing.md)
            .background(SpendWiseColors.surface.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
    }

    /// A recurring bill row skeleton.
    public struct BillRow: View {
        public init() {}

        public var body: some View {
            HStack(spacing: SpendWiseSpacing.md) {
                CirclePlaceholder(size: 36)
                VStack(alignment: .leading, spacing: 6) {
                    Bar(width: 110, height: 14)
                    Bar(width: 70, height: 11)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Bar(width: 60, height: 14)
                    Bar(width: 40, height: 11)
                }
            }
            .padding(.vertical, SpendWiseSpacing.md)
            .padding(.horizontal, SpendWiseSpacing.lg)
            .background(SpendWiseColors.surface.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
    }

    /// A section header skeleton.
    public struct SectionHeader: View {
        public init() {}

        public var body: some View {
            HStack {
                Bar(width: 120, height: 16)
                Spacer()
            }
        }
    }

    // MARK: - Split Skeletons

    /// A group card skeleton (cover tile + name + balance line).
    public struct GroupCard: View {
        public init() {}

        public var body: some View {
            HStack(spacing: SpendWiseSpacing.md) {
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .fill(SpendWiseColors.surface)
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 7) {
                    Bar(width: 140, height: 15)
                    Bar(width: 90, height: 11)
                }
                Spacer()
                Bar(width: 64, height: 15)
            }
            .padding(SpendWiseSpacing.lg)
            .background(SpendWiseColors.surface.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        }
    }

    /// The full Split tab cold-load scaffold: status strip, a couple of group
    /// cards, then a few activity rows — shaped like the real page so the
    /// content appears to "resolve" rather than pop in from a blank screen.
    public struct SplitScaffold: View {
        public init() {}

        public var body: some View {
            VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                Card(height: 60, cornerRadius: SpendWiseRadius.lg)   // status strip

                SectionHeader()
                VStack(spacing: SpendWiseSpacing.sm) {
                    GroupCard()
                    GroupCard()
                }

                SectionHeader()
                VStack(spacing: SpendWiseSpacing.sm) {
                    ExpenseRow()
                    ExpenseRow()
                    ExpenseRow()
                }
            }
            .accessibilityLabel("Loading shared expenses")
        }
    }

    /// Group-detail cold-load scaffold: cover hero, a balance card, activity.
    public struct GroupDetailScaffold: View {
        public init() {}

        public var body: some View {
            VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                Card(height: 180, cornerRadius: SpendWiseRadius.xl)   // cover hero
                Card(height: 92, cornerRadius: SpendWiseRadius.lg)    // balance card
                SectionHeader()
                VStack(spacing: SpendWiseSpacing.sm) {
                    ExpenseRow()
                    ExpenseRow()
                    ExpenseRow()
                }
            }
            .accessibilityLabel("Loading group")
        }
    }

    /// The full Home cold-load scaffold, shaped like the real dashboard —
    /// hero, budget card, a row of stat cards, then recent activity — so Home
    /// resolves in place instead of showing a spinner (which read as slower
    /// and less premium than the rest of the app's skeleton loads).
    public struct DashboardScaffold: View {
        public init() {}

        public var body: some View {
            VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                DashboardHero()
                BudgetProgressCard()
                HStack(spacing: SpendWiseSpacing.md) {
                    StatCard()
                    StatCard()
                }
                SectionHeader()
                VStack(spacing: SpendWiseSpacing.sm) {
                    ExpenseRow()
                    ExpenseRow()
                    ExpenseRow()
                }
            }
            .accessibilityLabel("Opening Home")
        }
    }

    /// Chart placeholder skeleton.
    public struct ChartPlaceholder: View {
        public init() {}

        public var body: some View {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                Bar(width: 100, height: 14)
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(0..<6, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(SpendWiseColors.surface)
                            .frame(height: CGFloat([40, 65, 50, 80, 55, 70][i]))
                    }
                }
                .frame(height: 80)
            }
            .padding(SpendWiseSpacing.lg)
            .background(SpendWiseColors.surface.opacity(0.5))
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        }
    }
}
#endif
