import SwiftUI
import FirebaseCore

@main
struct SpendWiseApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate

    @StateObject private var authService = AuthService()
    @StateObject private var currencyService = CurrencyService()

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
                }
                .onChange(of: authService.profile) { _, profile in
                    if let profile {
                        currencyService.configure(
                            hostCurrency: profile.hostCurrency,
                            homeCurrency: profile.homeCurrency
                        )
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
        return true
    }
}
