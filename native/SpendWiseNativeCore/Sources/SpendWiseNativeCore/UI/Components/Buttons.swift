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
            // Keep the title visible while loading (the spinner replaces the
            // icon slot) so the button width doesn't jump between states.
            HStack(spacing: SpendWiseSpacing.sm) {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                } else if let icon {
                    Image(systemName: icon)
                        .font(SpendWiseFont.scaled(size: size == .regular ? 15 : 13, weight: .semibold))
                }
                Text(title)
                    .font(size == .regular ? SpendWiseFont.subheadline : SpendWiseFont.body)
            }
            .foregroundStyle(isEnabled ? .white : SpendWiseColors.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, size == .regular ? 16 : 12)
            .padding(.horizontal, SpendWiseSpacing.lg)
        }
        // Solid fill — glass adds a gray-white film that kills the blue.
        // Pressed goes DARKER (physical), disabled goes NEUTRAL (never a
        // faded primary). The glow belongs to the FAB alone.
        .buttonStyle(PrimaryFillButtonStyle(isEnabled: isEnabled && !isLoading))
        .disabled(!isEnabled || isLoading)
    }
}

/// Fill logic for PrimaryButton: buttonBlue at rest, buttonBluePressed while
/// pressed, neutral surface when disabled.
struct PrimaryFillButtonStyle: ButtonStyle {
    let isEnabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous)
                    .fill(
                        isEnabled
                            ? (configuration.isPressed
                               ? SpendWiseColors.buttonBluePressed
                               : SpendWiseColors.buttonBlue)
                            : SpendWiseColors.surfaceActive
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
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
                        .font(SpendWiseFont.scaled(size: size == .regular ? 13 : 11, weight: .semibold))
                }
                Text(title)
                    .font(size == .regular ? SpendWiseFont.callout : SpendWiseFont.caption)
            }
            .foregroundStyle(SpendWiseColors.accentBlue)
            .padding(.horizontal, size == .regular ? SpendWiseSpacing.lg : SpendWiseSpacing.md)
            .padding(.vertical, size == .regular ? SpendWiseSpacing.sm : 6)
            .background(SpendWiseColors.blueSelectedSurface)
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(
                    SpendWiseColors.accentBlue.opacity(0.25),
                    lineWidth: 0.5
                )
            )
        }
        .buttonStyle(.spendWiseTappable)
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
                        .font(SpendWiseFont.scaled(size: size.iconSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: size.diameter, height: size.diameter)
                        .background(Circle().fill(SpendWiseColors.buttonBlue))
                        .shadow(color: SpendWiseColors.fabGlow, radius: 14, y: 6)
                case .neutral:
                    Image(systemName: icon)
                        .font(SpendWiseFont.scaled(size: size.iconSize, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .frame(width: size.diameter, height: size.diameter)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
            }
            // Make the entire circle tappable. Without this, an SF Symbol's hit
            // region is just the glyph, so taps on the glass ring fall through to
            // whatever sits behind the button (e.g. an expense row under the FAB).
            .contentShape(Circle())
            // HIG floor: the 32pt small variant still answers to a 44pt finger.
            .frame(
                minWidth: max(44, size.diameter),
                minHeight: max(44, size.diameter)
            )
            .contentShape(Rectangle())
        }
        // Press = darker, not fainter — faded blue reads as disabled.
        .buttonStyle(PressDarkenButtonStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// Physical press for filled controls: slight scale + darkening.
/// (Opacity dips are reserved for plain text/row taps.)
struct PressDarkenButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Full-surface tap style
//
// Drop-in replacement for `.plain` that makes the BUTTON'S WHOLE FRAME tappable
// — not just the visible glyph/text. SwiftUI's default hit region is the opaque
// content, so taps on the padding around an icon, a `Spacer()` gap, or a chip's
// corners miss and the user has to tap two or three times. Adding a rectangular
// `contentShape` fixes that everywhere this style is used, while keeping the
// chrome-free look (and a subtle press dim) of `.plain`.
public struct TappableButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            // A subtle press that scales down + dims, then springs back —
            // makes every tappable surface feel physical and high-end.
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.82 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

public extension ButtonStyle where Self == TappableButtonStyle {
    /// Like `.plain`, but the entire frame is tappable.
    static var spendWiseTappable: TappableButtonStyle { TappableButtonStyle() }
}
#endif
