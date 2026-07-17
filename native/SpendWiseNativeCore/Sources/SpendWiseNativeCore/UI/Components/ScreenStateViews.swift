#if canImport(SwiftUI)
import Foundation
import SwiftUI

// MARK: - ScreenStatusStyle

public enum ScreenStatusStyle {
    case info
    case success
    case warning
    case error

    var icon: String {
        switch self {
        case .info: return "arrow.triangle.2.circlepath"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .info: return SpendWiseColors.accentBlue
        case .success: return SpendWiseColors.accentGreen
        case .warning: return SpendWiseColors.accentOrange
        case .error: return SpendWiseColors.accentRed
        }
    }
}

// MARK: - ScreenErrorState
//
// Shared error card used by Dashboard / Expenses / Budget / Bills / Goals when
// the initial data load fails. Pre-existing screens duplicate this markup;
// new code should prefer this component.

public struct ScreenErrorState: View {
    private let message: String
    private let retry: (() async -> Void)?
    @State private var isRetrying = false

    public init(message: String, retry: (() async -> Void)? = nil) {
        self.message = message
        self.retry = retry
    }

    public var body: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(SpendWiseFont.scaled(size: 40))
                .foregroundStyle(SpendWiseColors.accentOrange)

            Text(Strings.Auth.somethingWentWrong)
                .font(SpendWiseFont.title2)
                .foregroundStyle(SpendWiseColors.textPrimary)

            Text(message)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)

            if let retry {
                PrimaryButton(Strings.Common.tryAgain, icon: "arrow.clockwise", isLoading: isRetrying) {
                    guard !isRetrying else { return }
                    isRetrying = true
                    Task {
                        await retry()
                        isRetrying = false
                    }
                }
                .padding(.top, SpendWiseSpacing.sm)
            }
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity)
        .padding(SpendWiseSpacing.xl)
    }
}

// MARK: - ScreenLoadingState

public struct ScreenLoadingState: View {
    private let title: String
    private let message: String?

    public init(
        title: String = "Loading…",
        message: String? = nil
    ) {
        self.title = title
        self.message = message
    }

    public var body: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            ProgressView()
                .controlSize(.large)
                .tint(SpendWiseColors.accentBlue)

            Text(title)
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            if let message {
                Text(message)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.xxxl)
        .padding(.horizontal, SpendWiseSpacing.xl)
    }
}

// MARK: - EmptyStateView
//
// The single shared empty-state presentation. Replaces the four bespoke
// variants today (Dashboard full-screen card, Expenses centered tray icon,
// Budget centered pie icon, Bills inline text) so a user's "no data"
// experience feels like the same app across every screen.
//
// Usage:
//   EmptyStateView(icon: "tray",
//                  title: "No expenses yet",
//                  message: "Tap + to add your first transaction.",
//                  action: .init(title: "Add Expense", perform: { ... }))

public struct EmptyStateView: View {
    public struct Action {
        let title: String
        let icon: String?
        let perform: () -> Void

        public init(title: String, icon: String? = nil, perform: @escaping () -> Void) {
            self.title = title
            self.icon = icon
            self.perform = perform
        }
    }

    private let icon: String
    private let iconTint: Color
    private let title: String
    private let message: String?
    private let action: Action?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasArrived = false

    public init(
        icon: String,
        iconTint: Color = SpendWiseColors.accentBlue,
        title: String,
        message: String? = nil,
        action: Action? = nil
    ) {
        self.icon = icon
        self.iconTint = iconTint
        self.title = title
        self.message = message
        self.action = action
    }

    public var body: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            // The glow circle: a soft radial halo behind a tinted icon —
            // the same light language as the theme's money glow, so an
            // empty screen still feels like this app.
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [iconTint.opacity(0.22), .clear],
                            center: .center,
                            startRadius: 8,
                            endRadius: 72
                        )
                    )
                    .frame(width: 144, height: 144)

                Circle()
                    .fill(iconTint.opacity(0.12))
                    .frame(width: 72, height: 72)
                    .overlay(
                        Circle().strokeBorder(iconTint.opacity(0.25), lineWidth: 0.8)
                    )

                Image(systemName: icon)
                    .font(SpendWiseFont.scaled(size: 28, weight: .medium))
                    .foregroundStyle(iconTint)
            }
            .frame(height: 110)
            .scaleEffect(hasArrived ? 1 : 0.7)
            .opacity(hasArrived ? 1 : 0)

            Text(title)
                .font(SpendWiseFont.title2)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .multilineTextAlignment(.center)
                .opacity(hasArrived ? 1 : 0)

            if let message {
                Text(message)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
                    .opacity(hasArrived ? 1 : 0)
            }

            if let action {
                PrimaryButton(action.title, icon: action.icon, size: .compact) {
                    action.perform()
                }
                .frame(maxWidth: 220)
                .padding(.top, SpendWiseSpacing.sm)
                .opacity(hasArrived ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.xxxl)
        .padding(.horizontal, SpendWiseSpacing.xl)
        .onAppear {
            if reduceMotion {
                hasArrived = true
            } else {
                withAnimation(SpendWiseMotionGrammar.arrive.delay(0.05)) {
                    hasArrived = true
                }
            }
        }
    }
}

// MARK: - ScreenErrorBanner
//
// Inline, compact error banner for when the screen can still show content
// alongside an error (e.g. stale-cache fallbacks). Matches the orange tint
// used across Dashboard / Expenses / Budget / Bills.

public struct ScreenErrorBanner: View {
    private let message: String

    public init(_ message: String) { self.message = message }

    public var body: some View {
        ScreenStatusBanner(message, style: .warning)
    }
}

// MARK: - ScreenStatusBanner

public struct ScreenStatusBanner: View {
    private let message: String
    private let detail: String?
    private let style: ScreenStatusStyle
    private let isLoading: Bool

    public init(
        _ message: String,
        detail: String? = nil,
        style: ScreenStatusStyle = .info,
        isLoading: Bool = false
    ) {
        self.message = message
        self.detail = detail
        self.style = style
        self.isLoading = isLoading
    }

    public var body: some View {
        HStack(alignment: .top, spacing: SpendWiseSpacing.sm) {
            Group {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(style.tint)
                } else {
                    Image(systemName: style.icon)
                        .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                        .foregroundStyle(style.tint)
                }
            }
            .frame(width: 18, height: 18)
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(style == .error || style == .warning ? style.tint : SpendWiseColors.textPrimary)
                    .lineLimit(2)

                if let detail {
                    Text(detail)
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(SpendWiseSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.tint.opacity(style == .info ? 0.08 : 0.1))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }
}

// MARK: - DataFreshnessText

public struct DataFreshnessText: View {
    private let date: Date?
    private let prefix: String

    public init(date: Date?, prefix: String = "Updated") {
        self.date = date
        self.prefix = prefix
    }

    public var body: some View {
        if let date {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentGreen)
                Text("\(prefix) \(Self.formatter.localizedString(for: date, relativeTo: Date()))")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .accessibilityLabel("\(prefix) \(date.formatted(date: .abbreviated, time: .shortened))")
        }
    }

    private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()
}
#endif
