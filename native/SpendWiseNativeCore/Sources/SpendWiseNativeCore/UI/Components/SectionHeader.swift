#if canImport(SwiftUI)
import SwiftUI

// MARK: - SectionHeader
//
// The app's single section-header component. Replaces the 3+ bespoke
// `sectionHeader()`, `sectionHeaderRow()`, and ad-hoc Text+HStack variants
// that accumulated across Dashboard / Bills / Expenses / Heatmap / Goals.
//
// Three optional trailing slots, mutually exclusive by design:
//   - `count`: small badge (Bills "3 upcoming", Goals "2 active")
//   - `chevron`: disclosure binding (Dashboard collapsibles)
//   - `action`: plain "See All" / "Edit" secondary action
//
// Title typography matches `SpendWiseFont.subheadline` to sit just below
// hero-level amounts and above body rows.

public struct SectionHeader: View {
    public enum Trailing {
        case none
        case count(Int)
        case chevron(Binding<Bool>)
        case action(title: String, icon: String? = nil, perform: () -> Void)
    }

    private let title: String
    private let subtitle: String?
    private let trailing: Trailing

    public init(
        _ title: String,
        subtitle: String? = nil,
        trailing: Trailing = .none
    ) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    public var body: some View {
        HStack(alignment: .center, spacing: SpendWiseSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SpendWiseFont.subheadline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }

            Spacer(minLength: 0)

            trailingContent
        }
        .padding(.horizontal, SpendWiseSpacing.xs)
        .contentShape(Rectangle())
        .onTapGesture {
            if case let .chevron(binding) = trailing {
                HapticFeedback.light()
                withAnimation(SpendWiseAnimation.standard) {
                    binding.wrappedValue.toggle()
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(chevronHint)
    }

    @ViewBuilder
    private var trailingContent: some View {
        switch trailing {
        case .none:
            EmptyView()
        case .count(let value):
            Text("\(value)")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .padding(.horizontal, SpendWiseSpacing.sm)
                .padding(.vertical, 3)
                .background(SpendWiseElevation.base.fill)
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(SpendWiseElevation.base.stroke, lineWidth: SpendWiseElevation.base.strokeWidth)
                )
        case .chevron(let isExpanded):
            Image(systemName: "chevron.down")
                .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textTertiary)
                .rotationEffect(.degrees(isExpanded.wrappedValue ? 0 : -90))
        case .action(let title, let icon, let perform):
            SecondaryButton(title, icon: icon, size: .compact, action: perform)
        }
    }

    private var chevronHint: String {
        if case let .chevron(binding) = trailing {
            return binding.wrappedValue ? "Double tap to collapse" : "Double tap to expand"
        }
        return ""
    }
}
#endif
