import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var authService: AuthService
    @EnvironmentObject private var currencyService: CurrencyService
    @StateObject private var viewModel = SettingsViewModel()

    @State private var showSignOutConfirm = false
    @State private var showCurrencyPicker = false
    @State private var currencyPickerTarget: SettingsViewModel.CurrencyPickerType = .home

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                headerSection
                profileSection
                currencySection
                streaksSection
                achievementsSection
                accountSection
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 100)
        }
        .background(Color.surfacePrimary)
        .onAppear {
            viewModel.profile = authService.profile
        }
        .sheet(isPresented: $showCurrencyPicker) {
            CurrencyPickerView(
                selectedCode: currencyPickerTarget == .home
                    ? Binding(
                        get: { viewModel.homeCurrency },
                        set: { code in
                            Task { await viewModel.updateHomeCurrency(code, authService: authService) }
                            currencyService.configure(hostCurrency: currencyService.hostCurrency, homeCurrency: code)
                        }
                    )
                    : Binding(
                        get: { viewModel.hostCurrency },
                        set: { code in
                            Task { await viewModel.updateHostCurrency(code, authService: authService) }
                            currencyService.configure(hostCurrency: code, homeCurrency: currencyService.homeCurrency)
                        }
                    ),
                title: currencyPickerTarget == .home ? "Home Currency" : "Host Currency"
            )
        }
        .alert("Sign Out?", isPresented: $showSignOutConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Sign Out", role: .destructive) {
                try? authService.signOut()
            }
        } message: {
            Text("Are you sure you want to sign out?")
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack {
            Text("Settings")
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(.textPrimary)
            Spacer()
        }
        .padding(.top, 8)
    }

    // MARK: - Profile

    private var profileSection: some View {
        GlassCard {
            HStack(spacing: 16) {
                // Avatar
                ZStack {
                    Circle()
                        .fill(Color.accentPrimary.opacity(0.2))
                        .frame(width: 56, height: 56)
                    Text(String(viewModel.displayName.prefix(1)).uppercased())
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(.accentPrimary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.displayName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.textPrimary)
                    Text(viewModel.email)
                        .font(.caption)
                        .foregroundColor(.textTertiary)
                }
                Spacer()
            }
        }
    }

    // MARK: - Currency

    private var currencySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Currency")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.textPrimary)

            GlassCard(padding: 0) {
                VStack(spacing: 0) {
                    settingsRow(
                        icon: "house",
                        title: "Home Currency",
                        subtitle: "Used for daily expenses",
                        value: viewModel.homeCurrency
                    ) {
                        currencyPickerTarget = .home
                        showCurrencyPicker = true
                    }
                    Divider().background(Color.borderSubtle)
                    settingsRow(
                        icon: "airplane",
                        title: "Host Currency",
                        subtitle: "Currency you earn in",
                        value: viewModel.hostCurrency
                    ) {
                        currencyPickerTarget = .host
                        showCurrencyPicker = true
                    }
                }
            }
        }
    }

    // MARK: - Streaks

    private var streaksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Streaks")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.textPrimary)

            HStack(spacing: 12) {
                GlassCard {
                    VStack(spacing: 4) {
                        Text("🔥")
                            .font(.title2)
                        Text("\(viewModel.currentStreak)")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundColor(.textPrimary)
                        Text("Current")
                            .font(.caption)
                            .foregroundColor(.textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                }

                GlassCard {
                    VStack(spacing: 4) {
                        Text("⚡")
                            .font(.title2)
                        Text("\(viewModel.longestStreak)")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundColor(.textPrimary)
                        Text("Longest")
                            .font(.caption)
                            .foregroundColor(.textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - Achievements

    private var achievementsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Achievements")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.textPrimary)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                ForEach(Constants.achievements) { achievement in
                    let isUnlocked = viewModel.unlockedAchievements.contains(where: { $0.id == achievement.id })
                    VStack(spacing: 6) {
                        Text(achievement.icon)
                            .font(.system(size: 28))
                            .opacity(isUnlocked ? 1.0 : 0.3)
                        Text(achievement.title)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(isUnlocked ? .textPrimary : .textTertiary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            }
            .glassCard()
        }
    }

    // MARK: - Account

    private var accountSection: some View {
        VStack(spacing: 12) {
            Button {
                showSignOutConfirm = true
            } label: {
                HStack {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .foregroundColor(.danger)
                    Text("Sign Out")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.danger)
                    Spacer()
                }
                .padding(16)
                .glassCard()
            }
        }
    }

    // MARK: - Helper

    private func settingsRow(icon: String, title: String, subtitle: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundColor(.accentPrimary)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.textPrimary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.textTertiary)
                }

                Spacer()

                Text(value)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.accentPrimary)

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.textTertiary)
            }
            .padding(16)
        }
    }
}
