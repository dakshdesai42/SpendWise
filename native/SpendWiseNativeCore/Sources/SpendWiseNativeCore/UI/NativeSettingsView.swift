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

// MARK: - NativeSettingsView
//
// Redesigned around frequency of use, in the grammar of Apple Settings:
// calm, monochrome rows with a single blue accent, no per-row colored icons,
// and quiet uppercase group labels. Three groups plus a bottom account zone:
//
//   You                identity card, currency, categories, appearance,
//                      merchant logos
//   Money & Automation heatmap, wallet import, notifications, app lock,
//                      change password
//   Support & Data     report a problem, privacy, diagnostics, refresh
//   (no header)        sign out, delete account, version footer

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
    /// Push pipeline self-diagnosis (nil hides the Diagnostics row).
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
    private let onShowSplitwiseImport: (() -> Void)?
    private let onShowBankConnections: (() -> Void)?
    private let onShowOnboarding: (() -> Void)?
    private let onEndOfDayReviewChange: ((Bool) -> Void)?
    private let onSafeToSpendNudgeChange: ((Bool) -> Void)?
    private let onWeeklyDigestChange: ((Bool) -> Void)?
    private let inactivityNudgesEnabled: Bool
    private let onInactivityNudgesChange: ((Bool) -> Void)?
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
    /// Enlarged versus the old 64pt previews — the theme miniatures are the
    /// one crafted moment on this screen, so they get room to be seen.
    private let themePreviewHeight: CGFloat = 88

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
        onShowSplitwiseImport: (() -> Void)? = nil,
        onShowBankConnections: (() -> Void)? = nil,
        onShowOnboarding: (() -> Void)? = nil,
        onEndOfDayReviewChange: ((Bool) -> Void)? = nil,
        onSafeToSpendNudgeChange: ((Bool) -> Void)? = nil,
        onWeeklyDigestChange: ((Bool) -> Void)? = nil,
        inactivityNudgesEnabled: Bool = true,
        onInactivityNudgesChange: ((Bool) -> Void)? = nil,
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
        self.inactivityNudgesEnabled = inactivityNudgesEnabled
        self.onInactivityNudgesChange = onInactivityNudgesChange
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
        self.onShowSplitwiseImport = onShowSplitwiseImport
        self.onShowBankConnections = onShowBankConnections
        self.onShowOnboarding = onShowOnboarding
        self.onEndOfDayReviewChange = onEndOfDayReviewChange
    }

    // MARK: - Screen

    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
            // Feedback banner
            if let feedback {
                feedbackBanner(feedback)
            }

            // MARK: You
            youGroup

            // MARK: Money & automation
            moneyAndAutomationGroup

            // MARK: Import
            importGroup

            // MARK: Support & data
            supportAndDataGroup

            // MARK: Account zone (no header)
            accountZone

            Spacer(minLength: 120)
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

    // MARK: - Group containers

    /// A quiet group: an uppercase whisper label above its cards. No icon
    /// badges — the screen's depth comes from grouping, not chrome.
    @ViewBuilder
    private func settingsGroup<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            quietGroupHeader(title)
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                content()
            }
        }
    }

    private func quietGroupHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(SpendWiseFont.label)
            .tracking(0.8)
            .foregroundStyle(SpendWiseColors.textTertiary)
            .padding(.horizontal, SpendWiseSpacing.xs)
            .accessibilityAddTraits(.isHeader)
    }

    /// A card of adjacent settings rows separated by hairline dividers —
    /// the Apple Settings grouped-list look, on the app's glass surface.
    @ViewBuilder
    private func settingsRowCard<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
        }
    }

    private var rowDivider: some View {
        Divider().overlay(SpendWiseColors.separator)
    }

    // MARK: - Row grammar

    /// The one row shape for the whole screen: title, optional trailing
    /// value, optional chevron. No icons, no color — calm and scannable.
    private func plainRow(
        title: String,
        subtitle: String? = nil,
        value: String? = nil,
        showChevron: Bool = false
    ) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }

            Spacer(minLength: 0)

            if let value {
                Text(value)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }

            if showChevron {
                Image(systemName: "chevron.right")
                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .padding(.vertical, SpendWiseLayout.rowVerticalPadding)
        .minTouchTarget()
    }

    // MARK: - You

    private var youGroup: some View {
        settingsGroup("You") {
            profileIdentityCard

            settingsRowCard {
                Button { showCurrencyPicker = true } label: {
                    plainRow(
                        title: "Currency",
                        value: profile?.currency ?? "USD",
                        showChevron: true
                    )
                }
                .buttonStyle(.spendWiseTappable)

                if onManageCategories != nil {
                    rowDivider
                    Button { onManageCategories?() } label: {
                        plainRow(title: "Manage Categories", showChevron: true)
                    }
                    .buttonStyle(.spendWiseTappable)
                }
            }

            appearanceCard

            settingsRowCard {
                merchantLogosToggle
            }
        }
    }

    /// The identity card: avatar (still tap-to-change via the existing
    /// PhotosPicker), name, email, and a small Edit affordance. No chip row.
    private var profileIdentityCard: some View {
        GlassCard {
            HStack(spacing: SpendWiseSpacing.md) {
                avatarView

                if let profile, onUpdateProfile != nil {
                    Button {
                        HapticFeedback.light()
                        showEditProfileSheet = true
                    } label: {
                        HStack(spacing: SpendWiseSpacing.md) {
                            profileNameAndEmail(profile)
                            Spacer(minLength: 0)
                            Text("Edit")
                                .font(SpendWiseFont.callout)
                                .foregroundStyle(SpendWiseColors.accentBlue)
                        }
                    }
                    .buttonStyle(.spendWiseTappable)
                    .accessibilityLabel("Edit profile")
                } else {
                    profileNameAndEmail(profile)
                    Spacer(minLength: 0)
                }
            }
            .minTouchTarget()
        }
    }

    private func profileNameAndEmail(_ profile: UserProfile?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(profile?.displayName ?? "SpendWise User")
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)
            if let email = profile?.email, !email.isEmpty {
                Text(email)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: Appearance

    /// THE crafted moment of the screen: a segmented control AND enlarged
    /// tappable miniatures of each theme, both driving the same preference.
    private var appearanceCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Appearance")
                        .font(SpendWiseFont.body)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text(appAppearance.subtitle)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }

                SegmentedControl(
                    selection: Binding<AppAppearancePreference>(
                        get: { appAppearance },
                        set: { appAppearance = $0 }
                    ),
                    segments: AppAppearancePreference.allCases.map {
                        SegmentedControl<AppAppearancePreference>.Segment(id: $0, label: $0.title)
                    }
                )

                // Three little windows into each mode — a theme deserves to be
                // SEEN before it's chosen, not read off a segmented control.
                HStack(spacing: SpendWiseSpacing.md) {
                    ForEach(AppAppearancePreference.allCases) { option in
                        themePreviewCard(option)
                    }
                }
            }
        }
    }

    @AppStorage(MerchantLogoView.preferenceKey) private var showMerchantLogos = true
    @AppStorage(AppAppearancePreference.storageKey) private var appAppearanceRawValue = AppAppearancePreference.system.rawValue

    private var appAppearance: AppAppearancePreference {
        get { AppAppearancePreference.value(for: appAppearanceRawValue) }
        nonmutating set { appAppearanceRawValue = newValue.rawValue }
    }

    private func themePreviewCard(_ option: AppAppearancePreference) -> some View {
        let isSelected = appAppearance == option
        return Button {
            HapticFeedback.selection()
            appAppearance = option
        } label: {
            VStack(spacing: SpendWiseSpacing.sm) {
                themePreviewCanvas(option)
                    .frame(height: themePreviewHeight)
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
                colors: [Color(red: 0.063, green: 0.063, blue: 0.075), Color(red: 0.031, green: 0.031, blue: 0.035)],
                startPoint: .top, endPoint: .bottom
            )
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(red: 0.082, green: 0.086, blue: 0.098))
                    .frame(height: 14)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(red: 0.082, green: 0.086, blue: 0.098))
                    .frame(height: 14)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
            }
            .padding(.horizontal, 10)
        }
    }

    private var merchantLogosToggle: some View {
        Toggle(isOn: $showMerchantLogos) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Merchant Logos")
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                // Accurate as of the icon proxy: requests go to SpendWise's
                // own server, which fetches the icon upstream, so the icon
                // provider sees the server rather than this device. Before
                // that the copy claimed the fetch was "anonymous" while the
                // device was calling Google directly with its own IP.
                Text("Show brand icons for known merchants. Icons load through SpendWise's server, so your device isn't revealed to the icon provider. Your merchant names, notes and amounts are never sent.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: SpendWiseColors.accentPrimary))
        .padding(.vertical, SpendWiseLayout.rowVerticalPadding)
    }

    // MARK: - Import

    /// Bringing money in from elsewhere had no home: Splitwise lived behind
    /// an unlabeled "•••" in the Split tab, and Wallet only surfaced as a
    /// banner when transactions happened to be waiting. Both are the same
    /// intent — "I have history somewhere else" — so they share one section
    /// that is always here, whether or not there is anything to review.
    @ViewBuilder
    private var importGroup: some View {
        if onShowBankConnections != nil || onShowSplitwiseImport != nil || onShowWalletImport != nil {
            settingsGroup("Connections & Import") {
                settingsRowCard {
                    if onShowBankConnections != nil {
                        Button {
                            HapticFeedback.light()
                            onShowBankConnections?()
                        } label: {
                            plainRow(
                                title: "Connected Banks",
                                subtitle: "Securely keep posted transactions up to date with Plaid.",
                                showChevron: true
                            )
                        }
                        .buttonStyle(.spendWiseTappable)
                    }

                    if onShowBankConnections != nil
                        && (onShowSplitwiseImport != nil || onShowWalletImport != nil) {
                        rowDivider
                    }

                    if onShowSplitwiseImport != nil {
                        Button {
                            HapticFeedback.light()
                            onShowSplitwiseImport?()
                        } label: {
                            plainRow(
                                title: "Import from Splitwise",
                                subtitle: "Bring a group's expenses over from a Splitwise CSV export.",
                                showChevron: true
                            )
                        }
                        .buttonStyle(.spendWiseTappable)
                    }

                    if onShowSplitwiseImport != nil && onShowWalletImport != nil {
                        rowDivider
                    }

                    if onShowWalletImport != nil {
                        Button {
                            HapticFeedback.light()
                            onShowWalletImport?()
                        } label: {
                            plainRow(
                                title: "Apple Wallet Import",
                                subtitle: "Review Apple Pay transactions and file them into categories.",
                                showChevron: true
                            )
                        }
                        .buttonStyle(.spendWiseTappable)
                    }
                }
            }
        }
    }

    // MARK: - Money & automation

    private var moneyAndAutomationGroup: some View {
        settingsGroup("Money & Automation") {
            settingsRowCard {
                if onShowHeatmap != nil {
                    Button { onShowHeatmap?() } label: {
                        plainRow(title: "Spending Heatmap", showChevron: true)
                    }
                    .buttonStyle(.spendWiseTappable)
                    rowDivider
                }

                Button {
                    HapticFeedback.light()
                    showNotificationPreferences = true
                } label: {
                    plainRow(
                        title: "Notifications",
                        value: notificationsSummary,
                        showChevron: true
                    )
                }
                .buttonStyle(.spendWiseTappable)

                if appLockAvailable {
                    rowDivider
                    appLockToggle
                }

                // Apple-only accounts have no password to change.
                if onChangePassword != nil && deleteAccountMethod == .password {
                    rowDivider
                    Button { showChangePasswordSheet = true } label: {
                        plainRow(title: "Change Password", showChevron: true)
                    }
                    .buttonStyle(.spendWiseTappable)
                }
            }
        }
    }

    /// A one-line summary of the five notification preference stores, e.g.
    /// "3 on" — or "Off" when everything is silenced.
    private var notificationsSummary: String {
        let enabled = [
            budgetAlerts.isEnabled,
            billReminders.isEnabled,
            endOfDayReviews.isEnabled,
            safeToSpendNudges.isEnabled,
            weeklyDigests.isEnabled,
            inactivityNudgesEnabled
        ].filter { $0 }.count
        return enabled == 0 ? "Off" : "\(enabled) on"
    }

    private var appLockToggle: some View {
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
                Text("Require authentication when reopening the app.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: SpendWiseColors.accentPrimary))
        .padding(.vertical, SpendWiseLayout.rowVerticalPadding)
    }

    // MARK: - Support & data

    private var supportAndDataGroup: some View {
        settingsGroup("Support & Data") {
            settingsRowCard {
                if onShowOnboarding != nil {
                    Button {
                        HapticFeedback.light()
                        onShowOnboarding?()
                    } label: {
                        plainRow(
                            title: "Replay Onboarding",
                            subtitle: "Preview the welcome tour and meet Pip again.",
                            showChevron: true
                        )
                    }
                    .buttonStyle(.spendWiseTappable)
                    rowDivider
                }

                if let onReportProblem {
                    Button {
                        AnalyticsTracker.shared.track(.reportProblemOpened)
                        onReportProblem()
                    } label: {
                        plainRow(title: "Report a Problem", showChevron: true)
                    }
                    .buttonStyle(.spendWiseTappable)
                    rowDivider
                } else if let supportURL {
                    Button {
                        AnalyticsTracker.shared.track(.supportOpened)
                        openURL(supportURL)
                    } label: {
                        plainRow(title: "Support", showChevron: true)
                    }
                    .buttonStyle(.spendWiseTappable)
                    rowDivider
                }

                if let privacyPolicyURL {
                    Button {
                        AnalyticsTracker.shared.track(.privacyPolicyOpened)
                        openURL(privacyPolicyURL)
                    } label: {
                        plainRow(title: "Privacy Policy", showChevron: true)
                    }
                    .buttonStyle(.spendWiseTappable)
                    rowDivider
                }

                if pushHealthProvider != nil {
                    Button {
                        AnalyticsTracker.shared.track(.diagnosticsOpened)
                        showDiagnosticsSheet = true
                    } label: {
                        plainRow(title: "Diagnostics", showChevron: true)
                    }
                    .buttonStyle(.spendWiseTappable)
                    rowDivider
                }

                Button {
                    HapticFeedback.light()
                    onRefresh()
                } label: {
                    plainRow(title: "Refresh Data", showChevron: false)
                }
                .buttonStyle(.spendWiseTappable)
            }
        }
    }

    // MARK: - Account zone

    /// Deliberate, not alarming: signing out is an ordinary act and reads
    /// like one; deletion is quiet text that still confirms in a sheet.
    private var accountZone: some View {
        VStack(spacing: SpendWiseSpacing.xs) {
            Button {
                HapticFeedback.light()
                onSignOut()
            } label: {
                Text("Sign Out")
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .frame(maxWidth: .infinity)
                    .minTouchTarget()
            }
            .buttonStyle(.spendWiseTappable)

            if onDeleteAccount != nil {
                Button { showDeleteAccountSheet = true } label: {
                    Text("Delete Account")
                        .font(SpendWiseFont.body)
                        .foregroundStyle(SpendWiseColors.accentRed)
                        .frame(maxWidth: .infinity)
                        .minTouchTarget()
                }
                .buttonStyle(.spendWiseTappable)
            }

            // Version footer. Triple-tap still opens Diagnostics.
            Text("Version \(diagnosticsInfo.version) (\(diagnosticsInfo.build))")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .frame(maxWidth: .infinity)
                .minTouchTarget()
                .onTapGesture(count: 3) {
                    AnalyticsTracker.shared.track(.diagnosticsOpened)
                    showDiagnosticsSheet = true
                }
                .padding(.top, SpendWiseSpacing.sm)
        }
        .padding(.top, SpendWiseSpacing.sm)
    }

    // MARK: - Notification preferences sheet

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

                alertToggle(
                    title: "Missing expense reminder",
                    subtitle: "At 8 PM, remind me if I have not logged any spending.",
                    isOn: Binding(
                        get: { inactivityNudgesEnabled },
                        set: {
                            AnalyticsTracker.shared.track(.notificationPreferenceChanged(kind: "inactivity_nudge", enabled: $0))
                            onInactivityNudgesChange?($0)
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
                    plainRow(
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
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showNotificationPreferences = false }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
        }
    }

    private var endOfDayReviewTimeText: String {
        var components = DateComponents()
        components.hour = endOfDayReviews.snapshot.hour
        components.minute = endOfDayReviews.snapshot.minute
        let date = Calendar.current.date(from: components) ?? Date()
        return date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute())
    }

    // MARK: - Avatar

    @ViewBuilder
    private var avatarView: some View {
        if onPhotoSelected != nil {
            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                avatarViewContent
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
            avatarViewContent
        }
    }

    private var avatarViewContent: some View {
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
    }

    #if canImport(UIKit)
    private var localAvatarImage: Image? {
        // Decoded once and cached — this runs on every body pass otherwise.
        guard let localAvatarData, let uiImage = LocalAvatarCache.image(for: localAvatarData) else {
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
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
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

    // MARK: - Test notification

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

    // MARK: - Reusable rows (notification sheet)

    /// Thin in-card header separating the notification subgroups.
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

// MARK: - Diagnostics sheet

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
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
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
