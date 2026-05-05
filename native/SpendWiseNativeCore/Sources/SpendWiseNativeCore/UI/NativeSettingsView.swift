#if canImport(SwiftUI)
import SwiftUI
import PhotosUI
#if canImport(UIKit)
import UIKit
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

public struct NativeSettingsView: View {
    @Environment(\.openURL) private var openURL
    @Bindable private var budgetAlerts: BudgetAlertPreferencesStore
    @Bindable private var billReminders: BillReminderPreferencesStore
    private let profile: UserProfile?
    private let localAvatarData: Data?
    private let privacyPolicyURL: URL?
    private let supportURL: URL?
    private let diagnosticsInfo: SettingsDiagnosticsInfo
    private let currencyPickerPresentationToken: Int
    private let onUpdateProfile: ((String, String, String?) async throws -> ProfileUpdateResult)?
    private let onChangePassword: ((String, String) async throws -> Void)?
    private let onDeleteAccount: ((String) async throws -> Void)?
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
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isUploadingPhoto = false
    @State private var showCurrencyPicker = false
    @State private var showEditProfileSheet = false
    @State private var showChangePasswordSheet = false
    @State private var showDeleteAccountSheet = false
    @State private var showDiagnosticsSheet = false
    @State private var didTrackSettingsOpen = false
    @State private var feedback: SettingsFeedback?

    private let profileAvatarSize: CGFloat = 64

    public init(
        budgetAlerts: BudgetAlertPreferencesStore,
        billReminders: BillReminderPreferencesStore,
        profile: UserProfile?,
        localAvatarData: Data? = nil,
        privacyPolicyURL: URL? = nil,
        supportURL: URL? = nil,
        diagnosticsInfo: SettingsDiagnosticsInfo = SettingsDiagnosticsInfo(),
        currencyPickerPresentationToken: Int = 0,
        onUpdateProfile: ((String, String, String?) async throws -> ProfileUpdateResult)? = nil,
        onChangePassword: ((String, String) async throws -> Void)? = nil,
        onDeleteAccount: ((String) async throws -> Void)? = nil,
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
        onShowHeatmap: (() -> Void)? = nil
    ) {
        self.budgetAlerts = budgetAlerts
        self.billReminders = billReminders
        self.profile = profile
        self.localAvatarData = localAvatarData
        self.privacyPolicyURL = privacyPolicyURL
        self.supportURL = supportURL
        self.diagnosticsInfo = diagnosticsInfo
        self.currencyPickerPresentationToken = currencyPickerPresentationToken
        self.onUpdateProfile = onUpdateProfile
        self.onChangePassword = onChangePassword
        self.onDeleteAccount = onDeleteAccount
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
    }

    public var body: some View {
        List {
            // Feedback banner
            if let feedback {
                Section {
                    feedbackBanner(feedback)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                accountReadinessCard
            } header: {
                sectionLabel("Account Status")
            }

            // MARK: Account
            Section {
                profileRow
                if onUpdateProfile != nil {
                    editProfileButton
                }
            } header: {
                sectionLabel("Account")
            }

            // MARK: Preferences
            Section {
                currencyRow
                if onManageCategories != nil {
                    categoriesRow
                }
            } header: {
                sectionLabel("Preferences")
            }

            // MARK: Notifications
            // Budget alerts + bill reminders were previously two separate top-level
            // Settings sections. They share the "nudge me about my money" mental
            // model, so they live under one Notifications header now, with a thin
            // in-section subhead separating the budget vs bills groups.
            Section {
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
            } header: {
                sectionLabel("Notifications")
            }

            // MARK: Security
            Section {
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

                if onChangePassword != nil {
                    Button { showChangePasswordSheet = true } label: {
                        HStack(spacing: SpendWiseSpacing.md) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 15, weight: .semibold))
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
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                sectionLabel("Security")
            }

            if privacyPolicyURL != nil || supportURL != nil || onReportProblem != nil {
                Section {
                    if let privacyPolicyURL {
                        Button {
                            AnalyticsTracker.shared.track(.privacyPolicyOpened)
                            openURL(privacyPolicyURL)
                        } label: {
                            settingsRow(
                                icon: "hand.raised.fill",
                                iconColor: SpendWiseColors.accentBlue,
                                title: "Privacy Policy",
                                subtitle: "See how SpendWise stores and protects your data",
                                showChevron: true
                            )
                        }
                        .buttonStyle(.plain)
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
                                subtitle: "Get help, troubleshooting tips, and contact support",
                                showChevron: true
                            )
                        }
                        .buttonStyle(.plain)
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
                                subtitle: "Send diagnostics context to support",
                                showChevron: true
                            )
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    sectionLabel("Legal & Support")
                }
            }

            // MARK: Data & Tools
            // Heatmap used to live under "Preferences" — but it's a report, not a
            // setting, so it sits here with Refresh Data as the "tools & data
            // controls" group.
            Section {
                if onShowHeatmap != nil {
                    heatmapRow
                }
                Button(action: onRefresh) {
                    settingsRow(
                        icon: "arrow.clockwise",
                        iconColor: SpendWiseColors.accentBlue,
                        title: "Refresh Data",
                        subtitle: "Sync latest data from the server",
                        showChevron: false
                    )
                }
                .buttonStyle(.plain)

                Button {
                    AnalyticsTracker.shared.track(.diagnosticsOpened)
                    showDiagnosticsSheet = true
                } label: {
                    settingsRow(
                        icon: "stethoscope",
                        iconColor: SpendWiseColors.accentCyan,
                        title: "Diagnostics",
                        subtitle: "\(diagnosticsInfo.configuration) build, \(diagnosticsInfo.buildChannel) channel",
                        showChevron: true
                    )
                }
                .buttonStyle(.plain)
            } header: {
                sectionLabel("Data & Tools")
            }

            // MARK: Account Actions
            // Sign Out and Delete Account are both destructive account-scoped
            // operations. Keeping them side-by-side (with Delete clearly
            // distinguished by tint) signals the destructive zone more
            // honestly than burying Delete under "Advanced".
            Section {
                Button(action: onSignOut) {
                    HStack {
                        Spacer()
                        Text("Sign Out")
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.accentOrange)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)

                if onDeleteAccount != nil {
                    Button { showDeleteAccountSheet = true } label: {
                        settingsRow(
                            icon: "trash.fill",
                            iconColor: SpendWiseColors.accentRed,
                            title: "Delete Account",
                            subtitle: "Permanently remove your data",
                            titleColor: SpendWiseColors.accentRed,
                            showChevron: false
                        )
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                sectionLabel("Account Actions")
            }

            // MARK: Footer
            Section {
                VStack(spacing: 4) {
                    Text("SpendWise")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    Text("Version 2")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.2))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, SpendWiseSpacing.md)
            }
            .listRowBackground(Color.clear)
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .scrollContentBackground(.hidden)
        .background(SpendWiseColors.background.ignoresSafeArea())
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
        .sheet(isPresented: $showDeleteAccountSheet) {
            if let onDeleteAccount {
                NativeSettingsDeleteAccountSheet(
                    email: profile?.email ?? "",
                    onDelete: { currentPassword in
                        try await onDeleteAccount(currentPassword)
                    }
                )
            }
        }
        .sheet(isPresented: $showDiagnosticsSheet) {
            NativeSettingsDiagnosticsSheet(info: diagnosticsInfo)
        }
        .sheet(isPresented: $showCurrencyPicker) {
            currencyPickerSheet(currentCode: profile?.currency ?? "USD")
        }
    }

    // MARK: - Account Status

    private var accountReadinessCard: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack(spacing: SpendWiseSpacing.md) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentGreen)
                    .frame(width: 42, height: 42)
                    .background(SpendWiseColors.accentGreen.opacity(0.14))
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text("Account is ready")
                        .font(SpendWiseFont.subheadline)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text("Profile, money preferences, security, and support are all in one place.")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: SpendWiseSpacing.sm) {
                settingsStatusPill(
                    icon: "person.crop.circle.fill",
                    label: profile?.displayName.isEmpty == false ? "Profile" : "Profile needed",
                    tint: profile?.displayName.isEmpty == false ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange
                )
                settingsStatusPill(
                    icon: "banknote.fill",
                    label: profile?.currency ?? "USD",
                    tint: SpendWiseColors.accentBlue
                )
                settingsStatusPill(
                    icon: "lock.shield.fill",
                    label: appLockEnabled ? appLockLabel : "Lock off",
                    tint: appLockEnabled ? SpendWiseColors.accentGreen : SpendWiseColors.textTertiary
                )
            }
        }
        .padding(.vertical, SpendWiseSpacing.xs)
    }

    private func settingsStatusPill(icon: String, label: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(label)
                .font(SpendWiseFont.label)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(tint.opacity(0.12))
        .clipShape(Capsule())
    }

    // MARK: - Account Section Rows

    private var profileRow: some View {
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
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    private var editProfileButton: some View {
        Button { showEditProfileSheet = true } label: {
            HStack(spacing: SpendWiseSpacing.md) {
                Image(systemName: "person.crop.circle.badge.pencil")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentBlue)
                Text("Edit Profile")
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .buttonStyle(.plain)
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
        .buttonStyle(.plain)
    }

    private var categoriesRow: some View {
        Button { onManageCategories?() } label: {
            settingsRow(
                icon: "tag.fill",
                iconColor: SpendWiseColors.accentCyan,
                title: "Categories",
                subtitle: "Add, edit, or archive categories",
                showChevron: true
            )
        }
        .buttonStyle(.plain)
    }

    private var heatmapRow: some View {
        Button { onShowHeatmap?() } label: {
            settingsRow(
                icon: "calendar.day.timeline.leading",
                iconColor: SpendWiseColors.accentOrange,
                title: "Spending Heatmap",
                subtitle: "Visualize daily spending intensity",
                showChevron: true
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Avatar

    @ViewBuilder
    private var avatarView: some View {
        if onPhotoSelected != nil {
            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                avatarViewContent(showsEditLabel: true)
            }
            .buttonStyle(.plain)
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
                            message: "Couldn't read the selected image.",
                            isError: true
                        )
                        return
                    }

                    #if canImport(UIKit)
                    guard let uiImage = UIImage(data: data),
                          let jpeg = uiImage.jpegData(compressionQuality: 0.7) else {
                        feedback = SettingsFeedback(
                            message: "Couldn't prepare the selected image.",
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
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        default:
                            initialsFallback
                        }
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
                    .font(.system(size: 10, weight: .medium))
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
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    // MARK: - Currency Picker Sheet

    private func currencyPickerSheet(currentCode: String) -> some View {
        NavigationStack {
            List {
                ForEach(SupportedCurrencies.all, id: \.code) { item in
                    Button {
                        if item.code != currentCode {
                            onCurrencyChange(item.code)
                        }
                        showCurrencyPicker = false
                    } label: {
                        HStack(spacing: SpendWiseSpacing.md) {
                            Text(item.flag)
                                .font(.title2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.code)
                                    .font(SpendWiseFont.body)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                                Text(item.name)
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                            }
                            Spacer()
                            if item.code == currentCode {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(SpendWiseColors.accentBlue)
                            }
                        }
                    }
                    .listRowBackground(SpendWiseColors.surface)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(SpendWiseColors.background.ignoresSafeArea())
            .navigationTitle("Select Currency")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showCurrencyPicker = false }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
            #if os(iOS)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            #endif
        }
    }

    // MARK: - Feedback

    private func feedbackBanner(_ feedback: SettingsFeedback) -> some View {
        HStack(spacing: 8) {
            Image(systemName: feedback.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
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
        return "Couldn't update profile photo."
    }

    // MARK: - Reusable Components

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(SpendWiseFont.label)
            .foregroundStyle(SpendWiseColors.textSecondary)
            .tracking(1)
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
            ZStack {
                Circle()
                    .fill(iconColor.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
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
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .padding(.vertical, 4)
    }

    private func notificationStatusRow(authorized: Bool, label: String, message: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: authorized ? "bell.badge.fill" : "bell.slash.fill")
                .font(.system(size: 15, weight: .semibold))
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
    }
}

private struct NativeSettingsDiagnosticsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let info: SettingsDiagnosticsInfo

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

                Section {
                    diagnosticsRow("Analytics", value: info.analyticsStatus)
                    diagnosticsRow("Crash Reporting", value: info.crashReportingStatus)
                } header: {
                    Text("Reporting")
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .scrollContentBackground(.hidden)
            .background(SpendWiseColors.background.ignoresSafeArea())
            .navigationTitle("Diagnostics")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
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
}
#endif
