import Foundation

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var profile: UserProfile?
    @Published var bankConnections: [BankConnection] = []
    @Published var isLoading = false
    @Published var showCurrencyPicker = false
    @Published var currencyPickerType: CurrencyPickerType = .home

    enum CurrencyPickerType {
        case home, host
    }

    // MARK: - Profile Info

    var displayName: String { profile?.displayName ?? "User" }
    var email: String { profile?.email ?? "" }
    var homeCurrency: String { profile?.homeCurrency ?? "USD" }
    var hostCurrency: String { profile?.hostCurrency ?? "USD" }
    var currentStreak: Int { profile?.currentStreak ?? 0 }
    var longestStreak: Int { profile?.longestStreak ?? 0 }

    var unlockedAchievements: [Achievement] {
        let ids = Set(profile?.achievements ?? [])
        return Constants.achievements.filter { ids.contains($0.id) }
    }

    var lockedAchievements: [Achievement] {
        let ids = Set(profile?.achievements ?? [])
        return Constants.achievements.filter { !ids.contains($0.id) }
    }

    // MARK: - Update Currency

    func updateHomeCurrency(_ code: String, authService: AuthService) async {
        do {
            try await authService.updateProfile(["homeCurrency": code])
            profile?.homeCurrency = code
        } catch {
            print("Error updating home currency: \(error)")
        }
    }

    func updateHostCurrency(_ code: String, authService: AuthService) async {
        do {
            try await authService.updateProfile(["hostCurrency": code])
            profile?.hostCurrency = code
        } catch {
            print("Error updating host currency: \(error)")
        }
    }

    // MARK: - Update Display Name

    func updateDisplayName(_ name: String, authService: AuthService) async {
        do {
            try await authService.updateProfile(["displayName": name])
            profile?.displayName = name
        } catch {
            print("Error updating display name: \(error)")
        }
    }
}
