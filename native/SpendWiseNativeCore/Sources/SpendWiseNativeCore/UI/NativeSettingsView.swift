#if canImport(SwiftUI)
import SwiftUI
import PhotosUI
#if canImport(UIKit)
import UIKit
#endif

public struct NativeSettingsView: View {
    @Bindable private var budgetAlerts: BudgetAlertPreferencesStore
    @Bindable private var billReminders: BillReminderPreferencesStore
    private let profile: UserProfile?
    private let localAvatarData: Data?
    private let onUpdateProfile: ((String, String, String?) async throws -> ProfileUpdateResult)?
    private let onChangePassword: ((String, String) async throws -> Void)?
    private let onDeleteAccount: ((String) async throws -> Void)?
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
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isUploadingPhoto = false
    @State private var showCurrencyPicker = false
    @State private var showEditProfileSheet = false
    @State private var showChangePasswordSheet = false
    @State private var showDeleteAccountSheet = false
    @State private var feedback: SettingsFeedback?

    private let profileAvatarSize: CGFloat = 64

    public init(
        budgetAlerts: BudgetAlertPreferencesStore,
        billReminders: BillReminderPreferencesStore,
        profile: UserProfile?,
        localAvatarData: Data? = nil,
        onUpdateProfile: ((String, String, String?) async throws -> ProfileUpdateResult)? = nil,
        onChangePassword: ((String, String) async throws -> Void)? = nil,
        onDeleteAccount: ((String) async throws -> Void)? = nil,
        appLockAvailable: Bool = false,
        appLockEnabled: Bool = false,
        appLockLabel: String = "App Lock",
        onAppLockChange: ((Bool) -> Void)? = nil,
        onSignOut: @escaping () -> Void,
        onRefresh: @escaping () -> Void,
        onCurrencyChange: @escaping (String) -> Void = { _ in },
        onPhotoSelected: ((Data) async throws -> String)? = nil,
        onPhotoPreviewChange: ((Data?) -> Void)? = nil,
        onManageCategories: (() -> Void)? = nil
    ) {
        self.budgetAlerts = budgetAlerts
        self.billReminders = billReminders
        self.profile = profile
        self.localAvatarData = localAvatarData
        self.onUpdateProfile = onUpdateProfile
        self.onChangePassword = onChangePassword
        self.onDeleteAccount = onDeleteAccount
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
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.xxl) {
                Text("Settings")
                    .font(SpendWiseFont.title)
                    .foregroundStyle(SpendWiseColors.textPrimary)

                if let feedback {
                    feedbackBanner(feedback)
                }

                profileSection

                // Preferences
                preferencesSection

                // Notifications
                notificationsSection

                // Security
                securitySection

                // Account actions
                accountSection

                appInfoSection

                Spacer(minLength: 80)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.top, SpendWiseSpacing.sm)
        }
        .background(SpendWiseColors.background.ignoresSafeArea())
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
    }

    // MARK: - Profile

    private var profileSection: some View {
        GlassCard(cornerRadius: SpendWiseRadius.xl) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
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

                if onUpdateProfile != nil {
                    Button {
                        showEditProfileSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "person.crop.circle.badge.pencil")
                                .font(.system(size: 15, weight: .semibold))
                            Text("Edit Profile")
                                .font(SpendWiseFont.callout)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .padding(.horizontal, SpendWiseSpacing.md)
                        .padding(.vertical, SpendWiseSpacing.md)
                        .background(SpendWiseColors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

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
                            message: "Profile photo uploads aren’t available in this build.",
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
                            message: "Couldn’t read the selected image.",
                            isError: true
                        )
                        return
                    }

                    #if canImport(UIKit)
                    guard let uiImage = UIImage(data: data),
                          let jpeg = uiImage.jpegData(compressionQuality: 0.7) else {
                        feedback = SettingsFeedback(
                            message: "Couldn’t prepare the selected image.",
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

    private func photoUploadErrorMessage(_ error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }

        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallback.isEmpty {
            return fallback
        }

        return "Couldn’t update profile photo."
    }

    private func profileUpdateMessage(for result: ProfileUpdateResult) -> String {
        if let pendingEmail = result.pendingEmailVerificationAddress {
            return "Profile updated. Check \(pendingEmail) to finish changing your email."
        }
        return "Account details updated."
    }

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
                        colors: [SpendWiseColors.accentBlue, SpendWiseColors.accentPurple],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text(initials.uppercased())
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    // MARK: - Preferences (Currency + Categories)

    private var preferencesSection: some View {
        let currentCode = profile?.currency ?? "USD"
        let selectedItem = SupportedCurrencies.all.first(where: { $0.code == currentCode })

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeader("Preferences", icon: "slider.horizontal.3")

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: 0) {
                    // Currency row
                    Button {
                        showCurrencyPicker = true
                    } label: {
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

                    if onManageCategories != nil {
                        Divider()
                            .background(Color.white.opacity(0.06))
                            .padding(.leading, 52)

                        // Categories row
                        Button {
                            onManageCategories?()
                        } label: {
                            settingsRow(
                                icon: "tag.fill",
                                iconColor: SpendWiseColors.accentPurple,
                                title: "Categories",
                                subtitle: "Add, edit, or archive categories",
                                showChevron: true
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .sheet(isPresented: $showCurrencyPicker) {
                currencyPickerSheet(currentCode: currentCode)
            }
        }
    }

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

    // MARK: - Notifications (Budget Alerts + Bill Reminders combined header)

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeader("Notifications", icon: "bell.fill")

            budgetAlertsCard
            billRemindersCard
        }
    }

    // MARK: - Security

    private var securitySection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeader("Security", icon: "lock.shield.fill")

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    Toggle(
                        isOn: Binding(
                            get: { appLockEnabled },
                            set: { onAppLockChange?($0) }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Use \(appLockLabel) to unlock")
                                .font(SpendWiseFont.body)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                            Text(
                                appLockAvailable
                                    ? "Require authentication when reopening the app."
                                    : "App lock isn’t available on this device."
                            )
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                        }
                    }
                    .toggleStyle(SwitchToggleStyle(tint: SpendWiseColors.accentBlue))
                    .disabled(!appLockAvailable)
                    .opacity(appLockAvailable ? 1 : 0.55)

                    if onChangePassword != nil {
                        Divider().background(Color.white.opacity(0.06))

                        Button {
                            showChangePasswordSheet = true
                        } label: {
                            HStack(spacing: 10) {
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
                }
            }
        }
    }

    // MARK: - Actions

    private var budgetAlertsCard: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                HStack(spacing: 8) {
                    Image(systemName: "chart.bar.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                    Text("Budget Alerts")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                }

                Divider().background(Color.white.opacity(0.06))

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

                notificationStatusRow(
                    authorized: budgetAlerts.authorizationStatus.isAuthorized,
                    label: budgetAlerts.authorizationStatus.label,
                    message: budgetAlerts.statusMessage
                )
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

    // MARK: - Account

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeader("Account", icon: "person.crop.circle")

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: 0) {
                    // Refresh Data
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

                    Divider()
                        .background(Color.white.opacity(0.06))
                        .padding(.leading, 52)

                    // Sign Out
                    Button(action: onSignOut) {
                        settingsRow(
                            icon: "rectangle.portrait.and.arrow.right",
                            iconColor: SpendWiseColors.accentOrange,
                            title: "Sign Out",
                            subtitle: nil,
                            showChevron: false
                        )
                    }
                    .buttonStyle(.plain)

                    if onDeleteAccount != nil {
                        Divider()
                            .background(Color.white.opacity(0.06))
                            .padding(.leading, 52)

                        // Delete Account
                        Button {
                            showDeleteAccountSheet = true
                        } label: {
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
                }
            }
        }
    }

    private var billRemindersCard: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentPurple)
                    Text("Bill Reminders")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                }

                Divider().background(Color.white.opacity(0.06))

                alertToggle(
                    title: "Enable recurring bill reminders",
                    subtitle: "Get notified when bills are coming due.",
                    isOn: Binding(
                        get: { billReminders.isEnabled },
                        set: { billReminders.isEnabled = $0 }
                    )
                )

                Divider().background(Color.white.opacity(0.06))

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

                Divider().background(Color.white.opacity(0.06))

                notificationStatusRow(
                    authorized: billReminders.authorizationStatus.isAuthorized,
                    label: billReminders.authorizationStatus.label,
                    message: billReminders.statusMessage
                )
            }
        }
    }

    // MARK: - App Info

    private var appInfoSection: some View {
        VStack(spacing: 4) {
            Text("SpendWise")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text("Version 2")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.2))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, SpendWiseSpacing.xl)
    }

    // MARK: - Reusable Components

    private func sectionHeader(_ title: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text(title)
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(SpendWiseColors.textPrimary)
        }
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
#endif
