import SwiftUI
import FirebaseCore
import CoreSpotlight

@main
struct SpendWiseApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate

    @StateObject private var authService = AuthService()
    @StateObject private var currencyService = CurrencyService()
    @StateObject private var prefetchManager = PrefetchManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(authService)
                .environmentObject(currencyService)
                .preferredColorScheme(.dark)
                .task {
                    // Configure currency service from user profile
                    if let profile = authService.profile {
                        currencyService.configure(
                            hostCurrency: profile.hostCurrency,
                            homeCurrency: profile.homeCurrency
                        )
                    }
                    await currencyService.fetchRates()

                    // Prefetch adjacent months for snappy navigation
                    if let uid = authService.userId {
                        prefetchManager.prefetchAdjacentMonths(
                            userId: uid,
                            currentMonth: DateHelpers.currentMonthKey()
                        )
                    }
                }
                .onChange(of: authService.profile) { _, profile in
                    if let profile {
                        currencyService.configure(
                            hostCurrency: profile.hostCurrency,
                            homeCurrency: profile.homeCurrency
                        )
                    }
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    // Handle Spotlight search tap → deep link to expense
                    Task {
                        if let expenseId = await SpotlightService.shared.expenseId(from: activity) {
                            print("Deep link to expense: \(expenseId)")
                            // Navigation can be handled via a shared @Published deep link state
                        }
                    }
                }
        }
    }
}

// MARK: - App Delegate

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        FirebaseApp.configure()
        // Prepare haptic engines at launch
        HapticManager.prepare()
        return true
    }
}
