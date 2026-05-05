#if canImport(SwiftUI)
import SwiftUI

// MARK: - SpendWiseButton
//
// The canonical button trio for the app. Replaces the four ad-hoc button
// languages that accumulated across screens (glass circle, tinted capsule,
// raw `.background(accentBlue).clipShape(Capsule())`, and bespoke edit pills).
//
// Usage rule:
//   - PrimaryButton: one per screen. The action the user came to do.
//   - SecondaryButton: supporting actions ("See All", "Edit", "Cancel").
//   - IconButton: circular glass icon used for FAB + month navigators.
//
// All three sit on `SpendWiseColors.background` and assume dark mode.

// MARK: Primary

public struct PrimaryButton: View {
    public enum Size { case regular, compact }

    private let title: String
    private let icon: String?
    private let size: Size
    private let isLoading: Bool
    private let isEnabled: Bool
    private let action: () -> Void

    public init(
        _ title: String,
        icon: String? = nil,
        size: Size = .regular,
        isLoading: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.size = size
        self.isLoading = isLoading
        self.isEnabled = isEnabled
        self.action = action
    }

    public var body: some View {
        Button(action: {
            guard isEnabled, !isLoading else { return }
            HapticFeedback.medium()
            action()
        }) {
            HStack(spacing: SpendWiseSpacing.sm) {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: size == .regular ? 15 : 13, weight: .semibold))
                }
                Text(isLoading ? "Working…" : title)
                    .font(size == .regular ? SpendWiseFont.subheadline : SpendWiseFont.body)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, size == .regular ? 16 : 12)
            .padding(.horizontal, SpendWiseSpacing.lg)
            .glassEffect(
                .regular.tint(.blue).interactive(),
                in: .rect(cornerRadius: SpendWiseRadius.lg)
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isLoading)
        .opacity(isEnabled ? 1 : 0.5)
    }
}

// MARK: Secondary

public struct SecondaryButton: View {
    public enum Size { case regular, compact }

    private let title: String
    private let icon: String?
    private let size: Size
    private let action: () -> Void

    public init(
        _ title: String,
        icon: String? = nil,
        size: Size = .regular,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: {
            HapticFeedback.light()
            action()
        }) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: size == .regular ? 13 : 11, weight: .semibold))
                }
                Text(title)
                    .font(size == .regular ? SpendWiseFont.callout : SpendWiseFont.caption)
            }
            .foregroundStyle(SpendWiseColors.accentBlue)
            .padding(.horizontal, size == .regular ? SpendWiseSpacing.lg : SpendWiseSpacing.md)
            .padding(.vertical, size == .regular ? SpendWiseSpacing.sm : 6)
            .background(SpendWiseColors.accentBlue.opacity(0.12))
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(
                    SpendWiseColors.accentBlue.opacity(0.25),
                    lineWidth: 0.5
                )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: Icon

public struct IconButton: View {
    public enum Size {
        case small   // 32pt — month nav, inline chrome
        case regular // 44pt — default
        case large   // 56pt — FAB

        var diameter: CGFloat {
            switch self {
            case .small:   return 32
            case .regular: return 44
            case .large:   return 56
            }
        }

        var iconSize: CGFloat {
            switch self {
            case .small:   return 14
            case .regular: return 17
            case .large:   return 22
            }
        }
    }

    public enum Tint {
        case accent  // Blue — primary action (FAB)
        case neutral // Glass — month nav, utility
    }

    private let icon: String
    private let size: Size
    private let tint: Tint
    private let isEnabled: Bool
    private let action: () -> Void

    public init(
        _ icon: String,
        size: Size = .regular,
        tint: Tint = .neutral,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.size = size
        self.tint = tint
        self.isEnabled = isEnabled
        self.action = action
    }

    public var body: some View {
        Button(action: {
            guard isEnabled else { return }
            HapticFeedback.light()
            action()
        }) {
            Group {
                switch tint {
                case .accent:
                    Image(systemName: icon)
                        .font(.system(size: size.iconSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: size.diameter, height: size.diameter)
                        .glassEffect(.regular.tint(.blue).interactive(), in: .circle)
                case .neutral:
                    Image(systemName: icon)
                        .font(.system(size: size.iconSize, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .frame(width: size.diameter, height: size.diameter)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
    }
}
#endif
