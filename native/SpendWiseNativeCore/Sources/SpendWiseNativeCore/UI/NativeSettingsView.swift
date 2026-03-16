#if canImport(SwiftUI)
import SwiftUI
import PhotosUI

public struct NativeSettingsView: View {
    @Bindable private var budgetAlerts: BudgetAlertPreferencesStore
    @Bindable private var billReminders: BillReminderPreferencesStore
    private let profile: UserProfile?
    private let onSignOut: () -> Void
    private let onRefresh: () -> Void
    private let onCurrencyChange: (String) -> Void
    private let onPhotoSelected: ((Data) async -> String?)?
    private let onManageCategories: (() -> Void)?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isUploadingPhoto = false
    @State private var showCurrencyPicker = false

    public init(
        budgetAlerts: BudgetAlertPreferencesStore,
        billReminders: BillReminderPreferencesStore,
        profile: UserProfile?,
        onSignOut: @escaping () -> Void,
        onRefresh: @escaping () -> Void,
        onCurrencyChange: @escaping (String) -> Void = { _ in },
        onPhotoSelected: ((Data) async -> String?)? = nil,
        onManageCategories: (() -> Void)? = nil
    ) {
        self.budgetAlerts = budgetAlerts
        self.billReminders = billReminders
        self.profile = profile
        self.onSignOut = onSignOut
        self.onRefresh = onRefresh
        self.onCurrencyChange = onCurrencyChange
        self.onPhotoSelected = onPhotoSelected
        self.onManageCategories = onManageCategories
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.xxl) {
                Text("Settings")
                    .font(SpendWiseFont.title)
                    .foregroundStyle(SpendWiseColors.textPrimary)

                profileSection
                currencySection
                if onManageCategories != nil {
                    categoriesSection
                }
                budgetAlertsSection
                billRemindersSection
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
        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
            VStack(spacing: 4) {
                ZStack {
                    if let photoURL = profile?.photoURL, let url = URL(string: photoURL) {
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
                .frame(width: 54, height: 54)
                .clipShape(Circle())

                Text("Edit")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(SpendWiseColors.accentBlue)
            }
        }
        .buttonStyle(.plain)
        .onChange(of: selectedPhotoItem) { _, newItem in
            Task {
                guard let newItem else { return }
                isUploadingPhoto = true
                defer { isUploadingPhoto = false }
                guard let data = try? await newItem.loadTransferable(type: Data.self) else { return }
                #if canImport(UIKit)
                guard let uiImage = UIImage(data: data),
                      let jpeg = uiImage.jpegData(compressionQuality: 0.7) else { return }
                #else
                let jpeg = data
                #endif
                _ = await onPhotoSelected?(jpeg)
            }
        }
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
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    // MARK: - Currency

    private var currencySection: some View {
        let currentCode = profile?.currency ?? "USD"
        let selectedItem = SupportedCurrencies.all.first(where: { $0.code == currentCode })

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("Currency")
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            Button {
                showCurrencyPicker = true
            } label: {
                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    HStack(spacing: SpendWiseSpacing.md) {
                        ZStack {
                            Circle()
                                .fill(SpendWiseColors.accentBlue.opacity(0.15))
                                .frame(width: 36, height: 36)
                            Image(systemName: "banknote.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.accentBlue)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your Currency")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                            if let item = selectedItem {
                                Text("\(item.flag) \(item.code) – \(item.name)")
                                    .font(SpendWiseFont.body)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                            } else {
                                Text(currentCode)
                                    .font(SpendWiseFont.body)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                            }
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                }
            }
            .buttonStyle(.plain)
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

    // MARK: - Categories

    private var categoriesSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("Categories")
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                Button {
                    onManageCategories?()
                } label: {
                    HStack(spacing: SpendWiseSpacing.md) {
                        ZStack {
                            Circle()
                                .fill(SpendWiseColors.accentPurple.opacity(0.15))
                                .frame(width: 36, height: 36)
                            Image(systemName: "tag.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.accentPurple)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Manage Categories")
                                .font(SpendWiseFont.body)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                            Text("Add, edit, reorder, or archive categories")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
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

    private var billRemindersSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("Bill Reminders")
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                    alertToggle(
                        title: "Enable recurring bill reminders",
                        subtitle: "Get notifications with actions to mark paid, snooze, or skip this month.",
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

                    HStack(spacing: 10) {
                        Image(systemName: billReminders.authorizationStatus.isAuthorized ? "bell.badge.fill" : "bell.slash.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(billReminders.authorizationStatus.isAuthorized ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(billReminders.authorizationStatus.label)
                                .font(SpendWiseFont.callout)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                            if let statusMessage = billReminders.statusMessage {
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
