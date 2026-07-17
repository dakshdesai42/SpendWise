#if canImport(SwiftUI)
import SwiftUI
import PhotosUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

public struct SettingsDiagnosticsInfo: Sendable {
    public let version: String
    public let build: String
    public let configuration: String
    public let analyticsStatus: String
    public let crashReportingStatus: String
    public let buildChannel: String

    public init(
        version: String = "2",
        build: String = "5",
        configuration: String = "Debug",
        analyticsStatus: String = "Not configured",
        crashReportingStatus: String = "Not configured",
        buildChannel: String = "development"
    ) {
        self.version = version
        self.build = build
        self.configuration = configuration
        self.analyticsStatus = analyticsStatus
        self.crashReportingStatus = crashReportingStatus
        self.buildChannel = buildChannel
    }
}

/// How Settings asks the user to confirm account deletion.
public enum SettingsAccountDeletionMethod: Sendable {
    /// Email/password account: confirm with the current password.
    case password
    /// Sign in with Apple account (no password): confirm with a fresh
    /// Apple authorization.
    case apple
}

public struct NativeSettingsView: View {
    @Environment(\.openURL) private var openURL
    @Bindable private var budgetAlerts: BudgetAlertPreferencesStore
    @Bindable private var billReminders: BillReminderPreferencesStore
    @Bindable private var endOfDayReviews: EndOfDayReviewPreferencesStore
    @Bindable private var safeToSpendNudges: SafeToSpendNudgePreferencesStore
    @Bindable private var weeklyDigests: WeeklyDigestPreferencesStore
    private let profile: UserProfile?
    private let localAvatarData: Data?
    private let privacyPolicyURL: URL?
    private let supportURL: URL?
    private let diagnosticsInfo: SettingsDiagnosticsInfo
    /// Push pipeline self-diagnosis (nil hides the section).
    private let pushHealthProvider: (() async -> PushNotificationHealth)?
    /// Queues an end-to-end test push; returns a user-facing outcome line.
    private let onSendTestPush: (() async -> String)?
    private let currencyPickerPresentationToken: Int
    private let onUpdateProfile: ((String, String, String?) async throws -> ProfileUpdateResult)?
    private let onChangePassword: ((String, String) async throws -> Void)?
    private let onDeleteAccount: ((AccountDeletionCredential) async throws -> Void)?
    private let deleteAccountMethod: SettingsAccountDeletionMethod
    private let onReportProblem: (() -> Void)?
    private let appLockAvailable: Bool
    private let appLockEnabled: Bool
    private let appLockLabel: String
    private let onAppLockChange: ((Bool) -> Void)?
    private let onSignOut: () -> Void
    private let onRefresh: () -> Void
    private let onCurrencyChange: (String) -> Void
    private let onPhotoSelected: ((Data) async throws -> String)?
    private let onPhotoPreviewChange: ((Data?) -> Void)?
    private let onManageCategories: (() -> Void)?
    private let onShowHeatmap: (() -> Void)?
    private let onShowWalletImport: (() -> Void)?
    private let onEndOfDayReviewChange: ((Bool) -> Void)?
    private let onSafeToSpendNudgeChange: ((Bool) -> Void)?
    private let onWeeklyDigestChange: ((Bool) -> Void)?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isUploadingPhoto = false
    @State private var showCurrencyPicker = false
    @State private var showEditProfileSheet = false
    @State private var showChangePasswordSheet = false
    @State private var showDeleteAccountSheet = false
    @State private var showDiagnosticsSheet = false
    @State private var showNotificationPreferences = false
    @State private var currencySearch = ""
    @State private var didTrackSettingsOpen = false
    @State private var feedback: SettingsFeedback?
    @State private var isSchedulingTestNotification = false

    private let profileAvatarSize: CGFloat = 64

    public init(
        budgetAlerts: BudgetAlertPreferencesStore,
        billReminders: BillReminderPreferencesStore,
        endOfDayReviews: EndOfDayReviewPreferencesStore,
        safeToSpendNudges: SafeToSpendNudgePreferencesStore,
        weeklyDigests: WeeklyDigestPreferencesStore,
        profile: UserProfile?,
        localAvatarData: Data? = nil,
        privacyPolicyURL: URL? = nil,
        supportURL: URL? = nil,
        diagnosticsInfo: SettingsDiagnosticsInfo = SettingsDiagnosticsInfo(),
        currencyPickerPresentationToken: Int = 0,
        onUpdateProfile: ((String, String, String?) async throws -> ProfileUpdateResult)? = nil,
        onChangePassword: ((String, String) async throws -> Void)? = nil,
        onDeleteAccount: ((AccountDeletionCredential) async throws -> Void)? = nil,
        deleteAccountMethod: SettingsAccountDeletionMethod = .password,
        onReportProblem: (() -> Void)? = nil,
        appLockAvailable: Bool = false,
        appLockEnabled: Bool = false,
        appLockLabel: String = "App Lock",
        onAppLockChange: ((Bool) -> Void)? = nil,
        onSignOut: @escaping () -> Void,
        onRefresh: @escaping () -> Void,
        onCurrencyChange: @escaping (String) -> Void = { _ in },
        onPhotoSelected: ((Data) async throws -> String)? = nil,
        onPhotoPreviewChange: ((Data?) -> Void)? = nil,
        onManageCategories: (() -> Void)? = nil,
        onShowHeatmap: (() -> Void)? = nil,
        onShowWalletImport: (() -> Void)? = nil,
        onEndOfDayReviewChange: ((Bool) -> Void)? = nil,
        onSafeToSpendNudgeChange: ((Bool) -> Void)? = nil,
        onWeeklyDigestChange: ((Bool) -> Void)? = nil,
        pushHealthProvider: (() async -> PushNotificationHealth)? = nil,
        onSendTestPush: (() async -> String)? = nil
    ) {
        self.budgetAlerts = budgetAlerts
        self.billReminders = billReminders
        self.endOfDayReviews = endOfDayReviews
        self.safeToSpendNudges = safeToSpendNudges
        self.weeklyDigests = weeklyDigests
        self.onSafeToSpendNudgeChange = onSafeToSpendNudgeChange
        self.onWeeklyDigestChange = onWeeklyDigestChange
        self.profile = profile
        self.localAvatarData = localAvatarData
        self.privacyPolicyURL = privacyPolicyURL
        self.supportURL = supportURL
        self.diagnosticsInfo = diagnosticsInfo
        self.pushHealthProvider = pushHealthProvider
        self.onSendTestPush = onSendTestPush
        self.currencyPickerPresentationToken = currencyPickerPresentationToken
        self.onUpdateProfile = onUpdateProfile
        self.onChangePassword = onChangePassword
        self.onDeleteAccount = onDeleteAccount
        self.deleteAccountMethod = deleteAccountMethod
        self.onReportProblem = onReportProblem
        self.appLockAvailable = appLockAvailable
        self.appLockEnabled = appLockEnabled
        self.appLockLabel = appLockLabel
        self.onAppLockChange = onAppLockChange
        self.onSignOut = onSignOut
        self.onRefresh = onRefresh
        self.onCurrencyChange = onCurrencyChange
        self.onPhotoSelected = onPhotoSelected
        self.onPhotoPreviewChange = onPhotoPreviewChange
        self.onManageCategories = onManageCategories
        self.onShowHeatmap = onShowHeatmap
        self.onShowWalletImport = onShowWalletImport
        self.onEndOfDayReviewChange = onEndOfDayReviewChange
    }

    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
            // Feedback banner
            if let feedback {
                feedbackBanner(feedback)
            }

            // Profile hero — the SpendWise identity, front and centre, matching
            // the hero treatment on Dashboard / Split.
            profileHero

            // MARK: Account
            if onUpdateProfile != nil {
                settingsSection("Account") {
                    editProfileButton
                }
            }

            // MARK: Preferences
            settingsSection("Preferences") {
                currencyRow
                if onManageCategories != nil {
                    categoriesRow
                }
                appearancePicker
                merchantLogosToggle
            }

            // MARK: Notifications
            // Budget alerts + bill reminders share one "nudge me about my money"
            // header, with thin in-card subheads separating the groups.
            settingsSection("Notifications") {
                Button {
                    HapticFeedback.light()
                    showNotificationPreferences = true
                } label: {
                    settingsRow(
                        icon: "bell.badge.fill",
                        iconColor: SpendWiseColors.accentOrange,
                        title: "Notification Preferences",
                        subtitle: nil,
                        showChevron: true
                    )
                }
                .buttonStyle(.spendWiseTappable)
            }

            // MARK: Security
            settingsSection("Security") {
                Toggle(
                    isOn: Binding(
                        get: { appLockEnabled },
                        set: {
                            AnalyticsTracker.shared.track(.appLockChanged(enabled: $0))
                            onAppLockChange?($0)
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use \(appLockLabel) to unlock")
                            .font(SpendWiseFont.body)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text(
                            appLockAvailable
                                ? "Require authentication when reopening the app."
                                : "App lock isn't available on this device."
                        )
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                }
                .toggleStyle(SwitchToggleStyle(tint: SpendWiseColors.accentBlue))
                .disabled(!appLockAvailable)
                .opacity(appLockAvailable ? 1 : 0.55)

                // Apple-only accounts have no password to change.
                if onChangePassword != nil && deleteAccountMethod == .password {
                    Button { showChangePasswordSheet = true } label: {
                        HStack(spacing: SpendWiseSpacing.md) {
                            Image(systemName: "key.fill")
                                .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.accentBlue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Change Password")
                                    .font(SpendWiseFont.body)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                                Text("Update your password from inside the app.")
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                    }
                    .buttonStyle(.spendWiseTappable)
                }
            }

            if privacyPolicyURL != nil || supportURL != nil || onReportProblem != nil {
                settingsSection("Legal & Support") {
                    if let privacyPolicyURL {
                        Button {
                            AnalyticsTracker.shared.track(.privacyPolicyOpened)
                            openURL(privacyPolicyURL)
                        } label: {
                            settingsRow(
                                icon: "hand.raised.fill",
                                iconColor: SpendWiseColors.accentBlue,
                                title: "Privacy Policy",
                                subtitle: nil,
                                showChevron: true
                            )
                        }
                        .buttonStyle(.spendWiseTappable)
                    }

                    if let supportURL {
                        Button {
                            AnalyticsTracker.shared.track(.supportOpened)
                            openURL(supportURL)
                        } label: {
                            settingsRow(
                                icon: "questionmark.bubble.fill",
                                iconColor: SpendWiseColors.accentGreen,
                                title: "Support",
                                subtitle: nil,
                                showChevron: true
                            )
                        }
                        .buttonStyle(.spendWiseTappable)
                    }

                    if let onReportProblem {
                        Button {
                            AnalyticsTracker.shared.track(.reportProblemOpened)
                            onReportProblem()
                        } label: {
                            settingsRow(
                                icon: "exclamationmark.bubble.fill",
                                iconColor: SpendWiseColors.accentOrange,
                                title: "Report a Problem",
                                subtitle: "Open support and share diagnostics if we need more detail",
                                showChevron: true
                            )
                        }
                        .buttonStyle(.spendWiseTappable)
                    }
                }
            }

            // MARK: Data & Tools
            // Heatmap is a report, not a setting, so it sits with Refresh Data.
            settingsSection("Data & Tools") {
                if onShowHeatmap != nil {
                    subgroupHeader("Insights")
                    heatmapRow
                }
                subgroupHeader("Data")
                if onShowWalletImport != nil {
                    walletImportRow
                }
                Button {
                    HapticFeedback.light()
                    onRefresh()
                } label: {
                    settingsRow(
                        icon: "arrow.triangle.2.circlepath",
                        iconColor: SpendWiseColors.accentCyan,
                        title: "Refresh Data",
                        subtitle: "Re-sync everything from the cloud right now",
                        showChevron: false
                    )
                }
                .buttonStyle(.spendWiseTappable)
            }

            // MARK: Account Actions
            // Deliberate, not alarming: signing out is an ordinary act and
            // reads like one; deletion states its consequences quietly and
            // still confirms before doing anything.
            settingsSection("Account Actions") {
                Button {
                    HapticFeedback.light()
                    onSignOut()
                } label: {
                    settingsRow(
                        icon: "rectangle.portrait.and.arrow.right",
                        iconColor: SpendWiseColors.textSecondary,
                        title: "Sign Out",
                        subtitle: "Your data stays saved — sign back in anytime",
                        showChevron: false
                    )
                }
                .buttonStyle(.spendWiseTappable)

                if onDeleteAccount != nil {
                    Divider().overlay(SpendWiseColors.separator)
                    Button { showDeleteAccountSheet = true } label: {
                        settingsRow(
                            icon: "trash",
                            iconColor: SpendWiseColors.accentRed,
                            title: "Delete Account",
                            subtitle: "Erases your data everywhere. You'll confirm first.",
                            titleColor: SpendWiseColors.accentRed,
                            showChevron: false
                        )
                    }
                    .buttonStyle(.spendWiseTappable)
                }
            }

            // Footer — branded wordmark. Triple-tap the version for Diagnostics.
            VStack(spacing: 6) {
                Text("SpendWise")
                    .font(SpendWiseFont.scaled(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [SpendWiseColors.accentBlue, SpendWiseColors.accentCyan],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                Text("Spend with intention.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text("Version \(diagnosticsInfo.version) (\(diagnosticsInfo.build))")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary.opacity(0.5))
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SpendWiseSpacing.lg)
            .contentShape(Rectangle())
            .onTapGesture(count: 3) {
                AnalyticsTracker.shared.track(.diagnosticsOpened)
                showDiagnosticsSheet = true
            }

            Spacer(minLength: 80)
            }
            .padding(.horizontal, SpendWiseLayout.screenMargin)
            .padding(.top, SpendWiseSpacing.sm)
            }
        .spendWiseScreenBackground()
        .tint(SpendWiseColors.accentBlue)
        .spendWiseLargeNavigationTitle("Settings")
        .onAppear {
            guard !didTrackSettingsOpen else { return }
            didTrackSettingsOpen = true
            AnalyticsTracker.shared.track(.settingsOpened)
        }
        .onChange(of: currencyPickerPresentationToken) { _, nextToken in
            guard nextToken > 0 else { return }
            showCurrencyPicker = true
        }
        .sheet(isPresented: $showEditProfileSheet) {
            if let profile, let onUpdateProfile {
                NativeSettingsProfileSheet(
                    profile: profile,
                    onSave: { displayName, email, currentPassword in
                        let result = try await onUpdateProfile(displayName, email, currentPassword)
                        feedback = SettingsFeedback(
                            message: profileUpdateMessage(for: result),
                            isError: false
                        )
                    }
                )
            }
        }
        .sheet(isPresented: $showChangePasswordSheet) {
            if let onChangePassword {
                NativeSettingsPasswordSheet(
                    onSave: { currentPassword, newPassword in
                        try await onChangePassword(currentPassword, newPassword)
                        feedback = SettingsFeedback(
                            message: "Password changed successfully.",
                            isError: false
                        )
                    }
                )
            }
        }
        .sheet(isPresented: $showNotificationPreferences) {
            notificationPreferencesSheet
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        }
        .sheet(isPresented: $showDeleteAccountSheet) {
            if let onDeleteAccount {
                NativeSettingsDeleteAccountSheet(
                    email: profile?.email ?? "",
                    method: deleteAccountMethod == .apple ? .apple : .password,
                    onDelete: { credential in
                        try await onDeleteAccount(credential)
                    }
                )
            }
        }
        .sheet(isPresented: $showDiagnosticsSheet) {
            NativeSettingsDiagnosticsSheet(
                info: diagnosticsInfo,
                pushHealthProvider: pushHealthProvider,
                onSendTestPush: onSendTestPush,
                accountEmail: profile?.email,
                currencyCode: profile?.currency
            )
        }
        .sheet(isPresented: $showCurrencyPicker) {
            currencyPickerSheet(currentCode: profile?.currency ?? "USD")
        }
        }
    }


    /// All notification toggles, in their own room — Settings stays a
    /// scannable index instead of a wall of switches.
    private var notificationPreferencesSheet: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {

                subgroupHeader("Budget alerts")

                alertToggle(
                    title: "Enable notifications",
                    subtitle: "Get helpful nudges when you're close to the limit.",
                    isOn: Binding(
                        get: { budgetAlerts.isEnabled },
                        set: {
                            AnalyticsTracker.shared.track(.notificationPreferenceChanged(kind: "budget_alerts", enabled: $0))
                            budgetAlerts.isEnabled = $0
                        }
                    )
                )

                alertToggle(
                    title: "80% + over-budget alerts",
                    subtitle: "Warn when you're close to or past the monthly budget.",
                    isOn: Binding(
                        get: { budgetAlerts.thresholdAlertsEnabled },
                        set: {
                            AnalyticsTracker.shared.track(.notificationPreferenceChanged(kind: "budget_threshold_alerts", enabled: $0))
                            budgetAlerts.thresholdAlertsEnabled = $0
                        }
                    )
                )
                .disabled(!budgetAlerts.isEnabled)
                .opacity(budgetAlerts.isEnabled ? 1 : 0.5)

                alertToggle(
                    title: "Projected overspend alerts",
                    subtitle: "Warn when current pacing is likely to finish above budget.",
                    isOn: Binding(
                        get: { budgetAlerts.forecastAlertsEnabled },
                        set: {
                            AnalyticsTracker.shared.track(.notificationPreferenceChanged(kind: "budget_forecast_alerts", enabled: $0))
                            budgetAlerts.forecastAlertsEnabled = $0
                        }
                    )
                )
                .disabled(!budgetAlerts.isEnabled)
                .opacity(budgetAlerts.isEnabled ? 1 : 0.5)

                notificationStatusRow(
                    authorized: budgetAlerts.authorizationStatus.isAuthorized,
                    label: budgetAlerts.authorizationStatus.label,
                    message: budgetAlerts.statusMessage
                )

                subgroupHeader("Bill reminders")

                alertToggle(
                    title: "Enable bill reminders",
                    subtitle: "Get notified when bills are coming due.",
                    isOn: Binding(
                        get: { billReminders.isEnabled },
                        set: {
                            AnalyticsTracker.shared.track(.notificationPreferenceChanged(kind: "bill_reminders", enabled: $0))
                            billReminders.isEnabled = $0
                        }
                    )
                )

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Look ahead")
                            .font(SpendWiseFont.body)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Spacer()
                        Text("\(billReminders.daysAhead) day\(billReminders.daysAhead == 1 ? "" : "s")")
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                    Stepper(
                        "Days Ahead",
                        value: Binding(
                            get: { billReminders.daysAhead },
                            set: { billReminders.daysAhead = $0 }
                        ),
                        in: 1...21
                    )
                    .labelsHidden()
                    .tint(SpendWiseColors.accentBlue)
                }
                .disabled(!billReminders.isEnabled)
                .opacity(billReminders.isEnabled ? 1 : 0.5)

                notificationStatusRow(
                    authorized: billReminders.authorizationStatus.isAuthorized,
                    label: billReminders.authorizationStatus.label,
                    message: billReminders.statusMessage
                )

                subgroupHeader("Daily review")

                alertToggle(
                    title: "Evening review notification",
                    subtitle: "At \(endOfDayReviewTimeText), SpendWise asks what it may have missed today.",
                    isOn: Binding(
                        get: { endOfDayReviews.isEnabled },
                        set: {
                            AnalyticsTracker.shared.track(.notificationPreferenceChanged(kind: "end_of_day_review", enabled: $0))
                            endOfDayReviews.isEnabled = $0
                            onEndOfDayReviewChange?($0)
                        }
                    )
                )

                notificationStatusRow(
                    authorized: endOfDayReviews.authorizationStatus.isAuthorized,
                    label: endOfDayReviews.authorizationStatus.label,
                    message: endOfDayReviews.statusMessage
                )

                subgroupHeader("Coaching & recaps")

                alertToggle(
                    title: "Daily safe-to-spend",
                    subtitle: "A morning nudge with what you can spend today and stay on track.",
                    isOn: Binding(
                        get: { safeToSpendNudges.isEnabled },
                        set: {
                            AnalyticsTracker.shared.track(.notificationPreferenceChanged(kind: "safe_to_spend_nudge", enabled: $0))
                            safeToSpendNudges.isEnabled = $0
                            onSafeToSpendNudgeChange?($0)
                        }
                    )
                )

                notificationStatusRow(
                    authorized: safeToSpendNudges.authorizationStatus.isAuthorized,
                    label: safeToSpendNudges.authorizationStatus.label,
                    message: safeToSpendNudges.statusMessage
                )

                alertToggle(
                    title: "Weekly digest",
                    subtitle: "A short written recap of your week — spending, bills, and split balances.",
                    isOn: Binding(
                        get: { weeklyDigests.isEnabled },
                        set: {
                            AnalyticsTracker.shared.track(.notificationPreferenceChanged(kind: "weekly_digest", enabled: $0))
                            weeklyDigests.isEnabled = $0
                            onWeeklyDigestChange?($0)
                        }
                    )
                )

                notificationStatusRow(
                    authorized: weeklyDigests.authorizationStatus.isAuthorized,
                    label: weeklyDigests.authorizationStatus.label,
                    message: weeklyDigests.statusMessage
                )

                // End-to-end sanity check: permission prompt + a real banner
                // in a few seconds, no server involved.
                Button {
                    Task { await sendTestNotification() }
                } label: {
                    settingsRow(
                        icon: "bell.badge.fill",
                        iconColor: SpendWiseColors.accentBlue,
                        title: isSchedulingTestNotification ? "Sending…" : "Send Test Notification",
                        subtitle: "A sample alert arrives in about 5 seconds",
                        showChevron: false
                    )
                }
                .buttonStyle(.spendWiseTappable)
                .disabled(isSchedulingTestNotification)

                        }
                    }
                    Spacer(minLength: SpendWiseSpacing.xxl)
                }
                .padding(SpendWiseSpacing.xl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Notifications")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showNotificationPreferences = false }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
        }
    }

    // MARK: - Section container

    /// Mirrors the Dashboard section pattern: a header label above a glass card
    /// that groups the rows, all on the screen's branded background — instead of
    /// the system grouped-`List` look.
    @ViewBuilder
    private func settingsSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            // The rich label (icon + subtitle) that was built for exactly
            // this — every section now introduces itself.
            sectionLabel(title)
            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    content()
                }
            }
        }
    }

    // MARK: - Account Section Rows

    /// Centered, branded identity hero: a glowing avatar (still tap-to-change
    /// via the existing PhotosPicker), name, email, and a currency chip.
    private var profileHero: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            avatarView
                .background(
                    Circle()
                        .fill(SpendWiseColors.accentBlue.opacity(0.18))
                        .frame(width: profileAvatarSize + 28, height: profileAvatarSize + 28)
                        .blur(radius: 16)
                )

            VStack(spacing: 3) {
                Text(profile?.displayName ?? "SpendWise User")
                    .font(SpendWiseFont.headline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                if let email = profile?.email, !email.isEmpty {
                    Text(email)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .lineLimit(1)
                }
            }

            heroChip(icon: "creditcard.fill", text: profile?.currency ?? "USD")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, SpendWiseSpacing.lg)
        .padding(.bottom, SpendWiseSpacing.sm)
    }

    private func heroChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
            Text(text)
                .font(SpendWiseFont.caption.weight(.semibold))
        }
        .foregroundStyle(SpendWiseColors.accentBlue)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(SpendWiseColors.blueSelectedSurface)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(SpendWiseColors.accentBlue.opacity(0.25), lineWidth: 0.5))
    }

    private var editProfileButton: some View {
        Button { showEditProfileSheet = true } label: {
            HStack(spacing: SpendWiseSpacing.md) {
                // "person.crop.circle.badge.pencil" doesn't exist in the SF
                // Symbols set (rendered blank) — this one does.
                Image(systemName: "pencil.circle.fill")
                    .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentBlue)
                Text("Edit Profile")
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .buttonStyle(.spendWiseTappable)
    }

    // MARK: - Preferences Rows

    private var currencyRow: some View {
        let currentCode = profile?.currency ?? "USD"
        let selectedItem = SupportedCurrencies.all.first(where: { $0.code == currentCode })

        return Button { showCurrencyPicker = true } label: {
            settingsRow(
                icon: "banknote.fill",
                iconColor: SpendWiseColors.accentBlue,
                title: "Currency",
                subtitle: {
                    if let item = selectedItem {
                        return "\(item.flag) \(item.code) – \(item.name)"
                    }
                    return currentCode
                }(),
                showChevron: true
            )
        }
        .buttonStyle(.spendWiseTappable)
    }

    private var categoriesRow: some View {
        Button { onManageCategories?() } label: {
            settingsRow(
                icon: "tag.fill",
                iconColor: SpendWiseColors.accentCyan,
                title: "Categories",
                subtitle: nil,
                showChevron: true
            )
        }
        .buttonStyle(.spendWiseTappable)
    }

    private var heatmapRow: some View {
        Button { onShowHeatmap?() } label: {
            settingsRow(
                icon: "calendar.day.timeline.leading",
                iconColor: SpendWiseColors.accentOrange,
                title: "Spending Heatmap",
                subtitle: nil,
                showChevron: true
            )
        }
        .buttonStyle(.spendWiseTappable)
    }

    @AppStorage(MerchantLogoView.preferenceKey) private var showMerchantLogos = true
    @AppStorage(AppAppearancePreference.storageKey) private var appAppearanceRawValue = AppAppearancePreference.system.rawValue

    private var appAppearance: AppAppearancePreference {
        get { AppAppearancePreference.value(for: appAppearanceRawValue) }
        nonmutating set { appAppearanceRawValue = newValue.rawValue }
    }

    private var appearancePicker: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack(spacing: SpendWiseSpacing.md) {
                Image(systemName: "circle.lefthalf.filled")
                    .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentBlue)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Appearance")
                        .font(SpendWiseFont.body)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text(appAppearance.subtitle)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }

            // Three little windows into each mode — a theme deserves to be
            // SEEN before it's chosen, not read off a segmented control.
            HStack(spacing: SpendWiseSpacing.md) {
                ForEach(AppAppearancePreference.allCases) { option in
                    themePreviewCard(option)
                }
            }
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    private func themePreviewCard(_ option: AppAppearancePreference) -> some View {
        let isSelected = appAppearance == option
        return Button {
            HapticFeedback.selection()
            appAppearance = option
        } label: {
            VStack(spacing: 6) {
                themePreviewCanvas(option)
                    .frame(height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                            .strokeBorder(
                                isSelected ? SpendWiseColors.accentBlue : SpendWiseColors.surfaceBorder,
                                lineWidth: isSelected ? 2 : 0.5
                            )
                    )

                HStack(spacing: 3) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(SpendWiseFont.scaled(size: 10, weight: .bold))
                            .foregroundStyle(SpendWiseColors.accentBlue)
                    }
                    Text(option.title)
                        .font(SpendWiseFont.caption.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? SpendWiseColors.textPrimary : SpendWiseColors.textSecondary)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("\(option.title)\(isSelected ? ", selected" : "")")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    /// Literal theme colors on purpose — a preview shows THE THEME, not the
    /// current appearance.
    @ViewBuilder
    private func themePreviewCanvas(_ option: AppAppearancePreference) -> some View {
        switch option {
        case .light:
            daylightMiniature
        case .dark:
            midnightMiniature
        case .system:
            // Half daylight, half midnight — "follows your iPhone".
            ZStack {
                daylightMiniature
                midnightMiniature
                    .mask(
                        HStack(spacing: 0) {
                            Color.clear
                            Color.black
                        }
                    )
            }
        }
    }

    private var daylightMiniature: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.984, green: 0.973, blue: 0.945), Color(red: 0.933, green: 0.953, blue: 0.973)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(Color.white)
                    .frame(height: 14)
                    .shadow(color: Color.black.opacity(0.08), radius: 3, y: 1)
                RoundedRectangle(cornerRadius: 3).fill(Color.white)
                    .frame(height: 14)
                    .shadow(color: Color.black.opacity(0.08), radius: 3, y: 1)
            }
            .padding(.horizontal, 10)
        }
    }

    private var midnightMiniature: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.039, green: 0.075, blue: 0.133), Color(red: 0.02, green: 0.031, blue: 0.051)],
                startPoint: .top, endPoint: .bottom
            )
            RadialGradient(
                colors: [Color(red: 0.247, green: 0.514, blue: 0.973).opacity(0.35), Color.clear],
                center: .top, startRadius: 1, endRadius: 46
            )
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(red: 0.047, green: 0.071, blue: 0.122))
                    .frame(height: 14)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(red: 0.62, green: 0.757, blue: 1).opacity(0.18), lineWidth: 0.5))
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(red: 0.047, green: 0.071, blue: 0.122))
                    .frame(height: 14)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(red: 0.62, green: 0.757, blue: 1).opacity(0.18), lineWidth: 0.5))
            }
            .padding(.horizontal, 10)
        }
    }

    private var merchantLogosToggle: some View {
        Toggle(isOn: $showMerchantLogos) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Merchant logos")
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text("Show brand icons for known merchants. Fetched anonymously from a public icon service.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: SpendWiseColors.accentBlue))
        .padding(.vertical, SpendWiseSpacing.xs)
    }

    private var endOfDayReviewTimeText: String {
        var components = DateComponents()
        components.hour = endOfDayReviews.snapshot.hour
        components.minute = endOfDayReviews.snapshot.minute
        let date = Calendar.current.date(from: components) ?? Date()
        return date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute())
    }

    private var walletImportRow: some View {
        Button { onShowWalletImport?() } label: {
            settingsRow(
                icon: "wallet.bifold",
                iconColor: SpendWiseColors.accentBlue,
                title: "Apple Wallet Import",
                subtitle: "Review Apple Card & Apple Cash activity",
                showChevron: true
            )
        }
        .buttonStyle(.spendWiseTappable)
    }

    // MARK: - Avatar

    @ViewBuilder
    private var avatarView: some View {
        if onPhotoSelected != nil {
            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                avatarViewContent(showsEditLabel: true)
            }
            .buttonStyle(.spendWiseTappable)
            .onChange(of: selectedPhotoItem) { _, newItem in
                Task {
                    guard let newItem else { return }
                    guard let onPhotoSelected else {
                        feedback = SettingsFeedback(
                            message: "Profile photo uploads aren't available in this build.",
                            isError: true
                        )
                        selectedPhotoItem = nil
                        return
                    }

                    isUploadingPhoto = true
                    defer {
                        isUploadingPhoto = false
                        selectedPhotoItem = nil
                    }

                    guard let data = try? await newItem.loadTransferable(type: Data.self) else {
                        feedback = SettingsFeedback(
                            message: "SpendWise could not open that image. Choose a different photo.",
                            isError: true
                        )
                        return
                    }

                    #if canImport(UIKit)
                    // Downsample before encoding: a 12 MP camera photo becomes a
                    // small avatar, so we never upload — or later decode — a
                    // multi-megapixel image for a tiny circle.
                    guard let uiImage = UIImage(data: data),
                          let jpeg = uiImage.spendWiseDownsampled(maxPixel: 512).jpegData(compressionQuality: 0.7) else {
                        feedback = SettingsFeedback(
                            message: "SpendWise could not prepare that image. Choose a different photo.",
                            isError: true
                        )
                        return
                    }
                    #else
                    let jpeg = data
                    #endif

                    onPhotoPreviewChange?(jpeg)

                    do {
                        _ = try await onPhotoSelected(jpeg)
                        feedback = SettingsFeedback(
                            message: "Profile photo updated.",
                            isError: false
                        )
                    } catch {
                        onPhotoPreviewChange?(nil)
                        feedback = SettingsFeedback(
                            message: photoUploadErrorMessage(error),
                            isError: true
                        )
                    }
                }
            }
        } else {
            avatarViewContent(showsEditLabel: false)
        }
    }

    private func avatarViewContent(showsEditLabel: Bool) -> some View {
        VStack(spacing: 4) {
            ZStack {
                if let localAvatarImage {
                    localAvatarImage
                        .resizable()
                        .scaledToFill()
                } else if let photoURL = profile?.photoURL, let url = URL(string: photoURL) {
                    CachedImage(url: url, targetSize: profileAvatarSize) { image in
                        image
                            .resizable()
                            .scaledToFill()
                    } placeholder: {
                        initialsFallback
                    }
                } else {
                    initialsFallback
                }

                if isUploadingPhoto {
                    Circle()
                        .fill(Color.black.opacity(0.4))
                    ProgressView()
                        .tint(.white)
                }
            }
            .frame(width: profileAvatarSize, height: profileAvatarSize)
            .clipShape(Circle())

            if showsEditLabel {
                Text("Edit")
                    .font(SpendWiseFont.scaled(size: 10, weight: .medium))
                    .foregroundStyle(SpendWiseColors.accentBlue)
            }
        }
    }

    #if canImport(UIKit)
    private var localAvatarImage: Image? {
        guard let localAvatarData, let uiImage = UIImage(data: localAvatarData) else {
            return nil
        }
        return Image(uiImage: uiImage)
    }
    #else
    private var localAvatarImage: Image? { nil }
    #endif

    private var initialsFallback: some View {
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
                        colors: [SpendWiseColors.accentBlue, SpendWiseColors.accentCyan],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text(initials.uppercased())
                .font(SpendWiseFont.scaled(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    // MARK: - Currency Picker Sheet

    private func currencyPickerSheet(currentCode: String) -> some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    // Search — same styled field language as Add Friend.
                    HStack(spacing: SpendWiseSpacing.md) {
                        Image(systemName: "magnifyingglass")
                            .font(SpendWiseFont.scaled(size: 14, weight: .medium))
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        TextField("Search currency or country", text: $currencySearch)
                            .font(SpendWiseFont.body)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .tint(SpendWiseColors.accentBlue)
                            .autocorrectionDisabled()
                        if !currencySearch.isEmpty {
                            Button {
                                currencySearch = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(SpendWiseFont.scaled(size: 14, weight: .medium))
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                            }
                            .buttonStyle(.spendWiseTappable)
                            .accessibilityLabel("Clear search")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(SpendWiseColors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                            .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                    )

                    let filtered = filteredCurrencies(currentCode: currentCode)

                    // The current currency stays pinned on top while browsing.
                    if currencySearch.isEmpty,
                       let current = SupportedCurrencies.all.first(where: { $0.code == currentCode }) {
                        sectionLabelText("CURRENT")
                        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                            currencyPickerRow(current, isCurrent: true, currentCode: currentCode)
                        }
                        sectionLabelText("ALL CURRENCIES")
                    }

                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                        VStack(spacing: 2) {
                            ForEach(Array(filtered.enumerated()), id: \.element.code) { index, item in
                                if index > 0 {
                                    Divider().overlay(SpendWiseColors.separator)
                                }
                                currencyPickerRow(item, isCurrent: item.code == currentCode, currentCode: currentCode)
                            }
                            if filtered.isEmpty {
                                Text("No currency matches \"\(currencySearch)\".")
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, SpendWiseSpacing.lg)
                            }
                        }
                    }

                    Spacer(minLength: SpendWiseSpacing.xxl)
                }
                .padding(SpendWiseSpacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .spendWiseScreenBackground()
            .navigationTitle("Currency")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        currencySearch = ""
                        showCurrencyPicker = false
                    }
                    .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
            .onDisappear { currencySearch = "" }
        }
    }

    private func filteredCurrencies(currentCode: String) -> [CurrencyItem] {
        let query = currencySearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = SupportedCurrencies.all
        guard !query.isEmpty else {
            return all.filter { $0.code != currentCode }
        }
        return all.filter {
            $0.code.lowercased().contains(query) || $0.name.lowercased().contains(query)
        }
    }

    private func currencyPickerRow(_ item: CurrencyItem, isCurrent: Bool, currentCode: String) -> some View {
        Button {
            HapticFeedback.selection()
            if item.code != currentCode {
                onCurrencyChange(item.code)
            }
            currencySearch = ""
            showCurrencyPicker = false
        } label: {
            HStack(spacing: SpendWiseSpacing.md) {
                Text(item.flag)
                    .font(.title3)
                    .frame(width: 34, height: 34)
                    .background(SpendWiseColors.surfaceActive)
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.code)
                        .font(SpendWiseFont.callout.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text(item.name)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if isCurrent {
                    Image(systemName: "checkmark.circle.fill")
                        .font(SpendWiseFont.scaled(size: 17, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
            .padding(.vertical, SpendWiseSpacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("\(item.name), \(item.code)\(isCurrent ? ", current" : "")")
    }

    private func sectionLabelText(_ text: String) -> some View {
        Text(text)
            .font(SpendWiseFont.label)
            .tracking(0.8)
            .foregroundStyle(SpendWiseColors.textTertiary)
            .padding(.horizontal, SpendWiseSpacing.xs)
    }

    // MARK: - Feedback

    private func feedbackBanner(_ feedback: SettingsFeedback) -> some View {
        HStack(spacing: 8) {
            Image(systemName: feedback.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                .foregroundStyle(feedback.isError ? SpendWiseColors.accentRed : SpendWiseColors.accentGreen)
            Text(feedback.message)
                .font(SpendWiseFont.caption)
                .foregroundStyle(feedback.isError ? SpendWiseColors.accentRed : SpendWiseColors.accentGreen)
        }
        .padding(SpendWiseSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((feedback.isError ? SpendWiseColors.accentRed : SpendWiseColors.accentGreen).opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    private func profileUpdateMessage(for result: ProfileUpdateResult) -> String {
        if let pendingEmail = result.pendingEmailVerificationAddress {
            return "Profile updated. Check \(pendingEmail) to finish changing your email."
        }
        return "Account details updated."
    }

    private func photoUploadErrorMessage(_ error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }
        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallback.isEmpty { return fallback }
        return "SpendWise could not update your profile photo. Try another image."
    }

    @MainActor
    private func sendTestNotification() async {
        guard !isSchedulingTestNotification else { return }
        isSchedulingTestNotification = true
        defer { isSchedulingTestNotification = false }

        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()

        if settings.authorizationStatus == .notDetermined {
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                if granted {
                    AnalyticsTracker.shared.track(.notificationEnabled(kind: "push"))
                }
                settings = await center.notificationSettings()
            } catch {
                feedback = SettingsFeedback(
                    message: "SpendWise could not request notification permission. Try again from iPhone Settings.",
                    isError: true
                )
                return
            }
        }

        guard isNotificationAuthorized(settings.authorizationStatus) else {
            feedback = SettingsFeedback(
                message: "Notifications are off for SpendWise. Turn them on in iPhone Settings to test alerts.",
                isError: true
            )
            await refreshNotificationStatusMessages()
            return
        }

        let identifier = "spendwise.settings.test-notification"
        center.removePendingNotificationRequests(withIdentifiers: [identifier])

        let content = UNMutableNotificationContent()
        content.title = "SpendWise test"
        content.body = "Notifications are working. This arrived 5 seconds after you tapped Send Test Notification."
        content.sound = .default
        content.threadIdentifier = "spendwise.settings.test"
        content.userInfo = [
            "spendwiseNotificationType": "settingsTest"
        ]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)

        do {
            try await center.add(request)
            feedback = SettingsFeedback(
                message: "Test notification scheduled. It should appear in about 5 seconds.",
                isError: false
            )
            await refreshNotificationStatusMessages()
        } catch {
            feedback = SettingsFeedback(
                message: "SpendWise could not schedule the test notification. Try again in a moment.",
                isError: true
            )
        }
        #else
        feedback = SettingsFeedback(
            message: "This device does not support local notifications in this build.",
            isError: true
        )
        #endif
    }

    #if canImport(UserNotifications)
    private func isNotificationAuthorized(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return true
        default:
            return false
        }
    }

    @MainActor
    private func refreshNotificationStatusMessages() async {
        let budgetStatus = await BudgetAlertNotificationScheduler.shared.authorizationStatus()
        let billStatus = await BillReminderNotificationScheduler.shared.authorizationStatus()
        let reviewStatus = await EndOfDayReviewNotificationScheduler.shared.authorizationStatus()

        budgetAlerts.updateAuthorizationStatus(
            budgetStatus,
            message: budgetStatus == .denied
                ? "Turn notifications back on in iPhone Settings if you want budget alerts."
                : "A test notification can confirm alerts are working on this device."
        )
        billReminders.updateAuthorizationStatus(
            billStatus,
            message: billStatus == .denied
                ? "Turn notifications back on in iPhone Settings to receive recurring bill reminders."
                : "A test notification can confirm reminders are working on this device."
        )
        endOfDayReviews.updateAuthorizationStatus(
            reviewStatus,
            message: reviewStatus == .denied
                ? "Turn notifications back on in iPhone Settings to receive daily reviews."
                : "A test notification can confirm evening reviews are allowed on this device."
        )
    }
    #endif

    // MARK: - Reusable Components







    private func sectionLabel(_ title: String) -> some View {
        let metadata = settingsSectionMetadata(for: title)

        return HStack(alignment: .top, spacing: SpendWiseSpacing.sm) {
            SpendWiseIconContainer(size: 32, accent: metadata.color, style: .category) {
                Image(systemName: metadata.icon)
                    .font(SpendWiseFont.scaled(size: 12, weight: .bold))
                    .foregroundStyle(metadata.color)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .tracking(0.4)
                Text(metadata.subtitle)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .textCase(nil)
        .padding(.top, SpendWiseSpacing.sm)
        .padding(.bottom, SpendWiseSpacing.xs)
    }

    private func settingsSectionMetadata(for title: String) -> (subtitle: String, icon: String, color: Color) {
        switch title {
        case "Account":
            return ("Your profile and identity inside SpendWise.", "person.crop.circle.fill", SpendWiseColors.accentBlue)
        case "Preferences":
            return ("Tune the app's look, currency, categories, and merchant display.", "slider.horizontal.3", SpendWiseColors.accentCyan)
        case "Notifications":
            return ("Choose the money nudges that should reach you outside the app.", "bell.badge.fill", SpendWiseColors.accentOrange)
        case "Security":
            return ("Keep financial data guarded on this device.", "lock.shield.fill", SpendWiseColors.accentGreen)
        case "Legal & Support":
            return ("Privacy, support, and problem reporting.", "lifepreserver.fill", SpendWiseColors.accentBlue)
        case "Data & Tools":
            return ("Import, refresh, and inspect your spending data.", "tray.full.fill", SpendWiseColors.accentCyan)
        case "Account Actions":
            return ("Sign out, or remove your account entirely.", "person.crop.circle.badge.minus", SpendWiseColors.accentBlue)
        default:
            return ("", "circle.grid.2x2.fill", SpendWiseColors.accentBlue)
        }
    }

    /// Thin in-section header, used inside the merged Notifications section to
    /// distinguish the "Budget alerts" vs "Bill reminders" subgroups without
    /// having to split them into separate top-level Sections again.
    private func subgroupHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(SpendWiseFont.label)
            .foregroundStyle(SpendWiseColors.textTertiary)
            .tracking(0.8)
            .padding(.top, 4)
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
        .padding(.vertical, SpendWiseSpacing.xs)
    }

    private func settingsRow(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String?,
        titleColor: Color = SpendWiseColors.textPrimary,
        showChevron: Bool
    ) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            // Same premium tile as category/brand icons — Settings stops
            // looking like a utility screen the moment its icons match.
            SpendWiseIconContainer(size: 40, accent: iconColor, style: .category) {
                Image(systemName: icon)
                    .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                    .foregroundStyle(iconColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(titleColor)
                if let subtitle {
                    Text(subtitle)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }

            Spacer()

            if showChevron {
                Image(systemName: "chevron.right")
                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    private func notificationStatusRow(authorized: Bool, label: String, message: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: authorized ? "bell.badge.fill" : "bell.slash.fill")
                .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                .foregroundStyle(authorized ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                if let message {
                    Text(message)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }

            Spacer()
        }
        .padding(.vertical, SpendWiseSpacing.xs)
    }
}

private struct NativeSettingsDiagnosticsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copiedToClipboard = false
    @State private var pushHealth: PushNotificationHealth?
    @State private var pushTestMessage: String?
    @State private var isSendingTestPush = false

    let info: SettingsDiagnosticsInfo
    var pushHealthProvider: (() async -> PushNotificationHealth)? = nil
    var onSendTestPush: (() async -> String)? = nil
    let accountEmail: String?
    let currencyCode: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    diagnosticsRow("Version", value: info.version)
                    diagnosticsRow("Build", value: info.build)
                    diagnosticsRow("Configuration", value: info.configuration)
                    diagnosticsRow("Channel", value: info.buildChannel)
                } header: {
                    Text("Build")
                }

                if pushHealthProvider != nil {
                    Section {
                        HStack {
                            Text("Status")
                                .foregroundStyle(SpendWiseColors.textSecondary)
                            Spacer()
                            Text(pushHealth?.verdict ?? "Checking…")
                                .foregroundStyle((pushHealth?.isHealthy ?? false)
                                    ? SpendWiseColors.accentGreen
                                    : SpendWiseColors.accentOrange)
                        }
                        if let health = pushHealth {
                            HStack {
                                Text("Permission")
                                    .foregroundStyle(SpendWiseColors.textSecondary)
                                Spacer()
                                Text(health.authorizationStatus)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                            }
                            HStack {
                                Text("Push token")
                                    .foregroundStyle(SpendWiseColors.textSecondary)
                                Spacer()
                                Text(health.hasToken ? "…\(health.tokenSuffix ?? "")" : "none")
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                            }
                        }
                        if let onSendTestPush {
                            Button {
                                guard !isSendingTestPush else { return }
                                isSendingTestPush = true
                                pushTestMessage = nil
                                Task {
                                    pushTestMessage = await onSendTestPush()
                                    isSendingTestPush = false
                                }
                            } label: {
                                Text(isSendingTestPush ? "Sending…" : "Send Test Push")
                                    .foregroundStyle(SpendWiseColors.accentBlue)
                            }
                        }
                        if let pushTestMessage {
                            Text(pushTestMessage)
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textSecondary)
                        }
                    } header: {
                        Text("Push Notifications")
                    }
                    .listRowBackground(SpendWiseColors.surface)
                    .task {
                        pushHealth = await pushHealthProvider?()
                    }
                }

                Section {
                    diagnosticsRow("Analytics", value: info.analyticsStatus)
                    diagnosticsRow("Crash Reporting", value: info.crashReportingStatus)
                } header: {
                    Text("Reporting")
                }

                Section {
                    ShareLink(item: diagnosticsExportText, preview: SharePreview("SpendWise Diagnostics")) {
                        diagnosticsActionRow(
                            title: "Share Diagnostics",
                            subtitle: "Send build details when support asks for context",
                            systemImage: "square.and.arrow.up"
                        )
                    }

                    Button {
                        copyDiagnosticsToClipboard()
                    } label: {
                        diagnosticsActionRow(
                            title: copiedToClipboard ? "Copied to Clipboard" : "Copy Diagnostics",
                            subtitle: "Paste version, build, and account context into support",
                            systemImage: copiedToClipboard ? "checkmark.circle.fill" : "doc.on.doc"
                        )
                    }
                    .buttonStyle(.spendWiseTappable)
                } header: {
                    Text("Support")
                } footer: {
                    Text("Diagnostics include build details, channel, and your signed-in email if available. They do not include transactions or passwords.")
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .scrollContentBackground(.hidden)
            .spendWiseScreenBackground()
            .navigationTitle("Diagnostics")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        #endif
    }

    private var diagnosticsExportText: String {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        var lines = [
            "SpendWise Diagnostics",
            "Timestamp: \(timestamp)",
            "Version: \(info.version)",
            "Build: \(info.build)",
            "Configuration: \(info.configuration)",
            "Channel: \(info.buildChannel)",
            "Analytics: \(info.analyticsStatus)",
            "Crash Reporting: \(info.crashReportingStatus)"
        ]

        if let accountEmail, !accountEmail.isEmpty {
            lines.append("Account Email: \(accountEmail)")
        }

        if let currencyCode, !currencyCode.isEmpty {
            lines.append("Currency: \(currencyCode)")
        }

        return lines.joined(separator: "\n")
    }

    private func diagnosticsRow(_ title: String, value: String) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Text(title)
                .font(SpendWiseFont.body)
                .foregroundStyle(SpendWiseColors.textPrimary)
            Spacer()
            Text(value)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func diagnosticsActionRow(title: String, subtitle: String, systemImage: String) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: systemImage)
                .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                .foregroundStyle(SpendWiseColors.accentBlue)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text(subtitle)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }

            Spacer()
        }
    }

    private func copyDiagnosticsToClipboard() {
        #if canImport(UIKit)
        UIPasteboard.general.string = diagnosticsExportText
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnosticsExportText, forType: .string)
        #endif
        copiedToClipboard = true
    }
}
#endif
