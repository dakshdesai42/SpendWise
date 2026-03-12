#if canImport(SwiftUI)
import SwiftUI

public struct NativeSettingsView: View {
    @Bindable private var budgetAlerts: BudgetAlertPreferencesStore
    private let profile: UserProfile?
    private let onSignOut: () -> Void
    private let onRefresh: () -> Void

    public init(
        budgetAlerts: BudgetAlertPreferencesStore,
        profile: UserProfile?,
        onSignOut: @escaping () -> Void,
        onRefresh: @escaping () -> Void
    ) {
        self.budgetAlerts = budgetAlerts
        self.profile = profile
        self.onSignOut = onSignOut
        self.onRefresh = onRefresh
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.xxl) {
                Text("Settings")
                    .font(SpendWiseFont.title)
                    .foregroundStyle(SpendWiseColors.textPrimary)

                profileSection
                currencySection
                budgetAlertsSection
                actionsSection
                appInfoSection

                Spacer(minLength: 80)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.top, SpendWiseSpacing.sm)
        }
        .background(SpendWiseColors.background.ignoresSafeArea())
    }

    // MARK: - Profile

    private var profileSection: some View {
        GlassCard(cornerRadius: SpendWiseRadius.xl) {
            HStack(spacing: SpendWiseSpacing.lg) {
                avatarView
                VStack(alignment: .leading, spacing: 4) {
                    Text(profile?.displayName ?? "SpendWise User")
                        .font(SpendWiseFont.headline)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text(profile?.email ?? "user@spendwise.app")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                Spacer()
            }
        }
    }

    private var avatarView: some View {
        let initials = (profile?.displayName ?? "U")
            .components(separatedBy: " ")
            .prefix(2)
            .compactMap { $0.first }
            .map(String.init)
            .joined()

        return ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [SpendWiseColors.accentBlue, SpendWiseColors.accentPurple],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text(initials.uppercased())
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: 54, height: 54)
    }

    // MARK: - Currency

    private var currencySection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("Currencies")
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: SpendWiseSpacing.md) {
                    currencyRow(
                        label: "Home Currency",
                        value: profile?.homeCurrency ?? "USD",
                        icon: "house.fill",
                        color: SpendWiseColors.accentGreen
                    )
                    Divider().background(Color.white.opacity(0.06))
                    currencyRow(
                        label: "Host Currency",
                        value: profile?.hostCurrency ?? "USD",
                        icon: "globe",
                        color: SpendWiseColors.accentBlue
                    )
                }
            }
        }
    }

    private func currencyRow(label: String, value: String, icon: String, color: Color) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text(value)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
            }

            Spacer()
        }
    }

    // MARK: - Actions

    private var budgetAlertsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("Budget Alerts")
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    alertToggle(
                        title: "Enable budget notifications",
                        subtitle: "Get helpful nudges when you're close to the limit.",
                        isOn: Binding(
                            get: { budgetAlerts.isEnabled },
                            set: { budgetAlerts.isEnabled = $0 }
                        )
                    )

                    Divider().background(Color.white.opacity(0.06))

                    alertToggle(
                        title: "80% + over-budget alerts",
                        subtitle: "Warn when you're close to or past the monthly budget.",
                        isOn: Binding(
                            get: { budgetAlerts.thresholdAlertsEnabled },
                            set: { budgetAlerts.thresholdAlertsEnabled = $0 }
                        )
                    )
                    .disabled(!budgetAlerts.isEnabled)
                    .opacity(budgetAlerts.isEnabled ? 1 : 0.5)

                    Divider().background(Color.white.opacity(0.06))

                    alertToggle(
                        title: "Projected overspend alerts",
                        subtitle: "Warn when current pacing is likely to finish above budget.",
                        isOn: Binding(
                            get: { budgetAlerts.forecastAlertsEnabled },
                            set: { budgetAlerts.forecastAlertsEnabled = $0 }
                        )
                    )
                    .disabled(!budgetAlerts.isEnabled)
                    .opacity(budgetAlerts.isEnabled ? 1 : 0.5)

                    Divider().background(Color.white.opacity(0.06))

                    HStack(spacing: 10) {
                        Image(systemName: budgetAlerts.authorizationStatus.isAuthorized ? "bell.badge.fill" : "bell.slash.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(budgetAlerts.authorizationStatus.isAuthorized ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(budgetAlerts.authorizationStatus.label)
                                .font(SpendWiseFont.callout)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                            if let statusMessage = budgetAlerts.statusMessage {
                                Text(statusMessage)
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                            }
                        }

                        Spacer()
                    }
                }
            }
        }
    }

    private func alertToggle(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text(subtitle)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: SpendWiseColors.accentBlue))
    }

    private var actionsSection: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            Button(action: onRefresh) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Refresh Data")
                        .font(SpendWiseFont.body)
                }
                .foregroundStyle(SpendWiseColors.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
            }
            .buttonStyle(.plain)

            Button(action: onSignOut) {
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Sign Out")
                        .font(SpendWiseFont.body)
                }
                .foregroundStyle(SpendWiseColors.accentRed)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .glassEffect(.regular.tint(.red).interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - App Info

    private var appInfoSection: some View {
        VStack(spacing: SpendWiseSpacing.sm) {
            Text("SpendWise")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text("Native Prototype v1.0")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, SpendWiseSpacing.xl)
    }
}
#endif
