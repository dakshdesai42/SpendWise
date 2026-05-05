#if canImport(SwiftUI)
import SwiftUI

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
                .font(.system(size: 40))
                .foregroundStyle(SpendWiseColors.accentOrange)

            Text("Something went wrong")
                .font(SpendWiseFont.title2)
                .foregroundStyle(SpendWiseColors.textPrimary)

            Text(message)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)

            if let retry {
                PrimaryButton("Try Again", icon: "arrow.clockwise", isLoading: isRetrying) {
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

    public init(
        icon: String,
        iconTint: Color = SpendWiseColors.textTertiary,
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
            ZStack {
                Circle()
                    .fill(iconTint.opacity(0.12))
                    .frame(width: 72, height: 72)
                Image(systemName: icon)
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(iconTint)
            }
            .padding(.bottom, SpendWiseSpacing.xs)

            Text(title)
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .multilineTextAlignment(.center)

            if let message {
                Text(message)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            if let action {
                PrimaryButton(action.title, icon: action.icon, size: .compact) {
                    action.perform()
                }
                .frame(maxWidth: 220)
                .padding(.top, SpendWiseSpacing.sm)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.xxxl)
        .padding(.horizontal, SpendWiseSpacing.xl)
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
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(SpendWiseColors.accentOrange)
            Text(message)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.accentOrange)
        }
        .padding(SpendWiseSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SpendWiseColors.accentOrange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }
}
#endif
