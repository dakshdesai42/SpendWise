import UIKit
import WebKit
import ObjectiveC.runtime
import LocalAuthentication
import UniformTypeIdentifiers
import UserNotifications
import FirebaseCore
#if canImport(FirebaseAnalytics)
import FirebaseAnalytics
#endif
#if canImport(FirebaseCrashlytics)
import FirebaseCrashlytics
#endif
#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif
#if canImport(SpendWiseNativeCore)
import SwiftUI
import AppIntents
@preconcurrency import SpendWiseNativeCore

private final class FirebaseTelemetryService: AnalyticsService, CrashReportingService, @unchecked Sendable {
    func track(_ event: AnalyticsEvent) {
        #if canImport(FirebaseAnalytics)
        let parameters = event.parameters.reduce(into: [String: Any]()) { partial, item in
            partial[item.key] = item.value
        }
        Analytics.logEvent(event.name, parameters: parameters)
        #endif
        #if DEBUG
        print("[Analytics] \(event.name) \(event.parameters)")
        #endif
    }

    func setUser(id: String?, email: String?, currency: String?) {
        #if canImport(FirebaseAnalytics)
        Analytics.setUserID(id)
        #endif
        #if canImport(FirebaseCrashlytics)
        let crashlytics = Crashlytics.crashlytics()
        crashlytics.setUserID(id ?? "")
        // Deliberately NOT the email: crash logs need an identifier for
        // support lookups, not PII. The uid is enough to find the account.
        crashlytics.setCustomValue(currency ?? "", forKey: "currency")
        #endif
    }

    func setValue(_ value: String, forKey key: String) {
        #if canImport(FirebaseCrashlytics)
        Crashlytics.crashlytics().setCustomValue(value, forKey: key)
        #endif
    }

    func record(_ error: Error, context: String) {
        #if canImport(FirebaseCrashlytics)
        Crashlytics.crashlytics().record(error: error, userInfo: ["context": context])
        #endif
        #if DEBUG
        print("[CrashReporter] \(context): \(error.localizedDescription)")
        #endif
    }
}

private enum SpendWiseBuildInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "5"
    }

    static var configuration: String {
        #if DEBUG
        return "Debug"
        #else
        return "Release"
        #endif
    }

    static var buildChannel: String {
        Bundle.main.object(forInfoDictionaryKey: "SpendWiseBuildChannel") as? String ?? {
            #if DEBUG
            return "development"
            #else
            return "production"
            #endif
        }()
    }

    static var diagnosticsInfo: SettingsDiagnosticsInfo {
        SettingsDiagnosticsInfo(
            version: version,
            build: build,
            configuration: configuration,
            analyticsStatus: analyticsStatus,
            crashReportingStatus: crashReportingStatus,
            buildChannel: buildChannel
        )
    }

    static var analyticsStatus: String {
        #if canImport(FirebaseAnalytics)
        return "Firebase Analytics"
        #else
        return "Debug print fallback"
        #endif
    }

    static var crashReportingStatus: String {
        #if canImport(FirebaseCrashlytics)
        #if DEBUG
        return "Crashlytics ready, disabled in Debug"
        #else
        return "Crashlytics enabled"
        #endif
        #else
        return "Unavailable in this build"
        #endif
    }
}
#endif

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Long-press the app icon → straight into the composer.
        application.shortcutItems = [
            UIApplicationShortcutItem(
                type: (Bundle.main.bundleIdentifier ?? "app") + ".addExpense",
                localizedTitle: "Add Expense",
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "plus.circle.fill")
            )
        ]
        FirebaseApp.configure()
        #if canImport(SpendWiseNativeCore)
        // Re-register Siri phrases on every launch — App Shortcuts sometimes
        // miss registration on fresh installs / reinstalls otherwise.
        SpendWiseShortcuts.updateAppShortcutParameters()
        #endif
        #if canImport(FirebaseCrashlytics)
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(SpendWiseBuildInfo.configuration == "Release")
        #endif
        let telemetryService = FirebaseTelemetryService()
        AnalyticsTracker.shared.configure(service: telemetryService)
        CrashReporter.shared.configure(service: telemetryService)
        CrashReporter.shared.setValue(SpendWiseBuildInfo.configuration, forKey: "build_configuration")
        CrashReporter.shared.setValue(SpendWiseBuildInfo.buildChannel, forKey: "build_channel")
        AnalyticsTracker.shared.track(.appLaunched(
            configuration: SpendWiseBuildInfo.configuration,
            version: SpendWiseBuildInfo.version,
            build: SpendWiseBuildInfo.build
        ))
        UNUserNotificationCenter.current().delegate = self
        #if canImport(FirebaseMessaging)
        Messaging.messaging().delegate = self
        Messaging.messaging().token { token, _ in
            Task {
                await PushNotificationManager.shared.didReceiveFCMToken(token)
            }
        }
        #endif
        #if canImport(SpendWiseNativeCore)
        Task {
            await BillReminderNotificationScheduler.shared.configureCategories()
        }
        SpendWiseUIKitAppearance.apply(SpendWiseUIKitAppearance.storedPreference, window: window)
        #endif
        // NATIVE-ONLY BOOT: no storyboard, no webview, no launch-mode flag.
        // The window is created here and handed the SwiftUI app directly.
        let window = self.window ?? UIWindow(frame: UIScreen.main.bounds)
        self.window = window
        window.backgroundColor = .black
        #if canImport(SpendWiseNativeCore)
        let storedPreference = SpendWiseUIKitAppearance.storedPreference
        let host = UIHostingController(rootView: SpendWiseNativePrototypeHostView())
        host.overrideUserInterfaceStyle = SpendWiseUIKitAppearance.style(for: storedPreference)
        window.rootViewController = host
        SpendWiseUIKitAppearance.apply(storedPreference, window: window)
        #endif
        window.makeKeyAndVisible()
        return true
    }

    #if canImport(UIKit)
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        #if canImport(FirebaseMessaging)
        Messaging.messaging().apnsToken = deviceToken
        // Close the first-launch race: the FCM token fetched at app start can
        // fail with "no APNS token" — now that APNs registration completed,
        // fetch again so the device doc always ends up with a valid token.
        Messaging.messaging().token { token, _ in
            Task {
                await PushNotificationManager.shared.didReceiveFCMToken(token)
            }
        }
        #endif
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        print("Push registration failed: \(error.localizedDescription)")
    }
    #endif

    func applicationWillResignActive(_ application: UIApplication) {
        // Sent when the application is about to move from active to inactive state. This can occur for certain types of temporary interruptions (such as an incoming phone call or SMS message) or when the user quits the application and it begins the transition to the background state.
        // Use this method to pause ongoing tasks, disable timers, and invalidate graphics rendering callbacks. Games should use this method to pause the game.
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        // Use this method to release shared resources, save user data, invalidate timers, and store enough application state information to restore your application to its current state in case it is terminated later.
        // If your application supports background execution, this method is called instead of applicationWillTerminate: when the user quits.
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        // Called as part of the transition from the background to the active state; here you can undo many of the changes made on entering the background.
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        #if canImport(SpendWiseNativeCore)
        SpendWiseUIKitAppearance.apply(SpendWiseUIKitAppearance.storedPreference, window: window)
        #endif
    }

    func applicationWillTerminate(_ application: UIApplication) {
        // Called when the application is about to terminate. Save data if appropriate. See also applicationDidEnterBackground:.
    }

    @available(iOS, introduced: 2.0, deprecated: 26.0)
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        // Widget / external deep links (spendwise://add etc.) route through
        // the same navigation channel push notifications use.
        if url.scheme == "spendwise" {
            let destination = url.host ?? url.lastPathComponent
            NotificationCenter.default.post(
                name: .spendWisePushNavigationRequested,
                object: nil,
                userInfo: ["destination": destination]
            )
            return true
        }
        // No web layer: unrecognized URLs have nowhere to go.
        return false
    }

    func application(_ application: UIApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        // Universal Links land on the native app itself; nothing extra to do.
        return false
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        #if canImport(SpendWiseNativeCore)
        Task {
            await handleReminderNotificationAction(response)
            completionHandler()
        }
        #else
        completionHandler()
        #endif
    }

    // MARK: - Home-screen quick action ("Add Expense")

    func application(
        _ application: UIApplication,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        if shortcutItem.type.hasSuffix(".addExpense") {
            NotificationCenter.default.post(
                name: .spendWisePushNavigationRequested,
                object: nil,
                userInfo: ["destination": "add"]
            )
            completionHandler(true)
            return
        }
        completionHandler(false)
    }




    #if canImport(SpendWiseNativeCore)
    private func handleReminderNotificationAction(_ response: UNNotificationResponse) async {
        guard
            let payload = await BillReminderNotificationScheduler.shared.payload(
                from: response.notification.request.content.userInfo
            )
        else {
            return
        }

        switch response.actionIdentifier {
        case BillReminderNotificationScheduler.markPaidActionIdentifier:
            guard let bill = payload.toUpcomingBill() else { return }
            do {
                try await FirebaseRecurringService().markOccurrencePaid(userId: payload.userId, bill: bill)
            } catch {
                CrashReporter.shared.record(error, context: "notification.mark_bill_paid")
                print("[BillReminder] Failed to mark paid: \(error.localizedDescription)")
            }
        case BillReminderNotificationScheduler.skipMonthActionIdentifier:
            guard let dueDate = payload.dueDate else { return }
            do {
                try await FirebaseRecurringService().skipOccurrence(
                    userId: payload.userId,
                    recurringRuleId: payload.recurringRuleId,
                    dueDate: dueDate
                )
            } catch {
                CrashReporter.shared.record(error, context: "notification.skip_bill")
                print("[BillReminder] Failed to skip occurrence: \(error.localizedDescription)")
            }
        case BillReminderNotificationScheduler.snoozeActionIdentifier:
            await BillReminderNotificationScheduler.shared.scheduleSnoozedReminder(for: payload)
        default:
            routePushNotification(from: response.notification.request.content.userInfo)
        }
    }
    #endif

    private func routePushNotification(from userInfo: [AnyHashable: Any]) {
        var resolved = userInfo["destination"] as? String
        if resolved == nil { resolved = userInfo["route"] as? String }
        if resolved == nil, let type = userInfo["type"] as? String {
            // Server split pushes: land INSIDE the group they mention.
            switch type {
            case "split_expense_added", "split_expense_updated",
                 "split_expense_deleted", "split_settlement":
                if let groupId = userInfo["groupId"] as? String, !groupId.isEmpty {
                    resolved = "group:\(groupId)"
                } else {
                    resolved = "split"
                }
            case "split_friend_request", "split_friend_accepted":
                resolved = "split"
            default:
                break
            }
        }
        guard let destination = resolved, !destination.isEmpty else {
            return
        }

        AnalyticsTracker.shared.track(.appOpenedFromNotification(destination: destination))

        NotificationCenter.default.post(
            name: .spendWisePushNavigationRequested,
            object: nil,
            userInfo: ["destination": destination]
        )
    }

}

#if canImport(FirebaseMessaging)
extension AppDelegate: MessagingDelegate {
    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        Task {
            await PushNotificationManager.shared.didReceiveFCMToken(fcmToken)
        }
    }
}
#endif

extension Notification.Name {
    static let spendWisePushNavigationRequested = Notification.Name("SpendWisePushNavigationRequested")
}

private enum SpendWisePublicLinks {
    static var baseURL: URL? {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "SpendWisePublicBaseURL") as? String {
            let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let url = URL(string: trimmed) {
                return url
            }
        }

        return URL(string: "https://spendwise-5f4ed.web.app")
    }

    static var privacyPolicyURL: URL? {
        baseURL?.appendingPathComponent("privacy")
    }

    static var supportURL: URL? {
        baseURL?.appendingPathComponent("support")
    }
}

private struct PendingEntryToast {
    let message: String
    let style: ToastStyle
}

// The Capacitor web host (SpendWiseBridgeViewController + its toast/CSV/
// tab plumbing) was removed — SpendWise is native-only. The backend the
// web app shared lives on in `backend/`.

private enum SpendWiseNativeSecuritySettings {
    static let appLockEnabledDefaultsKey = "spendwise.biometric.enabled"
}

private enum SpendWiseFirstRunMoments {
    /// The very first logged entry gets a celebratory moment, exactly once
    /// per device (belt to `lastLogDate == nil`'s suspenders).
    static let firstEntryShownKey = "spendwise.firstEntryMoment.shown"
}

private enum SpendWiseUIKitAppearance {
    static func style(for preference: AppAppearancePreference) -> UIUserInterfaceStyle {
        switch preference {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }

    static var storedPreference: AppAppearancePreference {
        let rawValue = UserDefaults.standard.string(forKey: AppAppearancePreference.storageKey)
            ?? AppAppearancePreference.system.rawValue
        return AppAppearancePreference.value(for: rawValue)
    }

    static func apply(_ preference: AppAppearancePreference, window preferredWindow: UIWindow? = nil, presenter: UIViewController? = nil) {
        let style = style(for: preference)
        let windows = uniqueWindows(preferredWindow)

        for window in windows {
            window.overrideUserInterfaceStyle = style
            if let rootViewController = window.rootViewController {
                apply(style, to: rootViewController)
            }
        }

        if let presenter {
            apply(style, to: presenter)
        }
    }

    private static func uniqueWindows(_ preferredWindow: UIWindow?) -> [UIWindow] {
        var windows: [UIWindow] = []
        if let preferredWindow {
            windows.append(preferredWindow)
        }

        let sceneWindows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)

        for window in sceneWindows where !windows.contains(where: { $0 === window }) {
            windows.append(window)
        }

        return windows
    }

    private static func apply(_ style: UIUserInterfaceStyle, to viewController: UIViewController) {
        viewController.overrideUserInterfaceStyle = style

        for child in viewController.children {
            apply(style, to: child)
        }

        if let presentedViewController = viewController.presentedViewController {
            apply(style, to: presentedViewController)
        }
    }
}

private struct SpendWiseUIKitAppearanceUpdater: UIViewControllerRepresentable {
    let preference: AppAppearancePreference

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        SpendWiseUIKitAppearance.apply(preference, presenter: uiViewController)
        DispatchQueue.main.async {
            SpendWiseUIKitAppearance.apply(preference, presenter: uiViewController)
        }
    }
}

@available(iOS 17.0, *)
private struct SpendWiseNativePrototypeHostView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedTab = 0
    @State private var activeUserId: String?
    @State private var activeProfile: UserProfile?
    @State private var activeProfilePhotoData: Data?
    @State private var stateStore: AppStateStore
    @State private var bootstrapper: AppBootstrapper
    @State private var startupCoordinator: StartupCoordinator
    @State private var authViewModel: AuthFlowViewModel
    @State private var dashboardViewModel: DashboardViewModel
    @State private var expensesViewModel: ExpensesFeatureViewModel
    @State private var budgetViewModel: BudgetViewModel
    @State private var goalsViewModel: SavingsGoalViewModel
    @State private var recurringCenterViewModel: RecurringCenterViewModel
    @State private var categoryViewModel: CategoryViewModel?
    @State private var showEntryComposer = false
    /// THE SIGNATURE: cold-launch opening. The host is created once per
    /// process, so foregrounding never replays it.
    @State private var showSignatureLaunch = true
    @State private var showWalletImportInbox = false
    @State private var merchantDetailTarget: MerchantDetailTarget?
    @State private var merchantDetailViewModel: MerchantDetailViewModel?
    /// Splitwise-style shared expenses. Nil outside Firebase builds (the
    /// feature shares its backend with the web app's Split page).
    @State private var splitViewModel: SplitViewModel?
    /// On-device merchant→category model. Static so property initializers
    /// (e.g. the wallet view model below) can reference it; all state lives
    /// in UserDefaults keyed per user, so a single instance is correct.
    static let merchantLearner = MerchantCategoryLearner()
    @State private var walletImportViewModel = WalletImportViewModel(
        service: Self.makeWalletImportService(),
        stateStore: UserDefaultsWalletImportStateStore(),
        categorySuggester: merchantLearner
    )
    @State private var composerEntryType: EntryType = .expense
    @State private var editingExpense: Expense?
    /// Personal expense being sent into Split ("Split this" bridge).
    @State private var splittingExpense: Expense?
    /// Motion grammar: theme switch = WASH. Briefly true while the new
    /// mode's light sweeps down the screen.
    @State private var showThemeWash = false
    /// Nil = the Plan hub (three status cards); a value = drilled-in section.
    @State private var planSegment: NativePlanView.Segment? = nil
    /// Notification/deep-link request to open a specific Split group.
    @State private var pendingSplitGroupId: String?
    @State private var showCategoriesSheet = false
    @State private var toastManager = ToastManager()
    @State private var budgetAlertPreferences = BudgetAlertPreferencesStore()
    @State private var billReminderPreferences = BillReminderPreferencesStore()
    @State private var endOfDayReviewPreferences = EndOfDayReviewPreferencesStore()
    @State private var safeToSpendNudgePreferences = SafeToSpendNudgePreferencesStore()
    @State private var weeklyDigestPreferences = WeeklyDigestPreferencesStore()
    @State private var appLockEnabled = UserDefaults.standard.bool(forKey: SpendWiseNativeSecuritySettings.appLockEnabledDefaultsKey)
    @State private var isAppLocked = false
    @State private var shouldRequireUnlockOnActive = false
    @State private var isAuthenticatingAppLock = false
    @State private var appLockErrorMessage: String?
    @State private var pendingEntryToast: PendingEntryToast?
    @State private var isPreparingInitialExperience = false
    @State private var startupHydrationTask: Task<Void, Never>?
    @State private var billReminderSyncTask: Task<Void, Never>?
    @State private var lastBackgroundedAt: Date?
    /// Debounces the "became active" refresh sweep so the cold-launch double
    /// fire (this fires alongside `startBootstrap`) and rapid foreground flaps
    /// don't re-run the full network sweep back-to-back.
    @State private var lastActiveSweepAt: Date?
    @State private var showFirstLaunchOnboarding = false
    @State private var settingsCurrencyPickerToken = 0
    @State private var budgetEditPresentationToken = 0
    @State private var addBillPresentationToken = 0
    @AppStorage(AppAppearancePreference.storageKey) private var appAppearanceRawValue = AppAppearancePreference.system.rawValue

    private let monthKey: String
    private let authService: any AuthActionService
    private let recurringService: any RecurringService & RecurringSkipService
    private let goalsService: any GoalsDataService
    private let categoryService: (any CategoryService)?
    private let categoryMigration: CategoryMigrationService?
    private let profilePhotoService: (any ProfilePhotoService)?
    private let groupPhotoService: (any GroupPhotoService)?
    /// Stored so on-demand screens (merchant detail) can build their own
    /// view models without threading through existing VMs.
    private let expensesService: any ExpensesService

    private var appAppearancePreference: AppAppearancePreference {
        AppAppearancePreference.value(for: appAppearanceRawValue)
    }

    init() {
        let useFirebase = FirebaseApp.app() != nil

        let authService: any AuthActionService
        let expensesService: any ExpensesService
        let recurringService: any RecurringService & RecurringSkipService
        let budgetService: any BudgetDataService
        let goalsService: any GoalsDataService
        var categoryService: (any CategoryService)?

        var profilePhotoService: (any ProfilePhotoService)?
        var groupPhotoService: (any GroupPhotoService)?

        if useFirebase {
            let fbAuth = FirebaseAuthService()
            let fbExpenses = FirebaseExpensesService()
            let fbRecurring = FirebaseRecurringService()
            let fbBudget = FirebaseBudgetService()
            let fbGoals = FirebaseGoalsService()
            let fbCategories = FirebaseCategoryService()
            authService = fbAuth
            expensesService = fbExpenses
            recurringService = fbRecurring
            budgetService = fbBudget
            goalsService = fbGoals
            categoryService = fbCategories
            categoryMigration = CategoryMigrationService()
            profilePhotoService = FirebaseProfilePhotoService()
            groupPhotoService = FirebaseGroupPhotoService()
        } else {
            let store = NativePrototypeDataStore()
            let stubAuth = NativePrototypeAuthService(store: store)
            let stubExpenses = NativePrototypeExpensesService(store: store)
            let stubRecurring = NativePrototypeRecurringService(store: store)
            let stubBudget = NativePrototypeBudgetService(store: store)
            let stubGoals = NativePrototypeGoalsService(store: store)
            authService = stubAuth
            expensesService = stubExpenses
            recurringService = stubRecurring
            budgetService = stubBudget
            goalsService = stubGoals
            categoryService = nil
            categoryMigration = nil
            profilePhotoService = nil
            groupPhotoService = nil
        }

        let initialMonth = MonthKeyFormatter.monthKey(for: Date())
        let state = AppStateStore(initialPhase: .authLoading)
        let bootstrapper = AppBootstrapper(
            stateStore: state,
            authService: authService,
            expensesService: expensesService,
            recurringService: recurringService,
            budgetService: budgetService,
            goalsService: goalsService
        )

        _stateStore = State(initialValue: state)
        _bootstrapper = State(initialValue: bootstrapper)
        _startupCoordinator = State(initialValue: StartupCoordinator(bootstrapper: bootstrapper))
        _authViewModel = State(initialValue: AuthFlowViewModel(authService: authService))
        _dashboardViewModel = State(initialValue: DashboardViewModel(
            expensesService: expensesService,
            recurringService: recurringService,
            budgetService: budgetService,
            goalsService: goalsService
        ))
        _expensesViewModel = State(initialValue: ExpensesFeatureViewModel(
            month: initialMonth,
            expensesService: expensesService,
            recurringService: recurringService
        ))
        _budgetViewModel = State(initialValue: BudgetViewModel(
            month: initialMonth,
            budgetService: budgetService,
            expensesService: expensesService
        ))
        _goalsViewModel = State(initialValue: SavingsGoalViewModel(goalsService: goalsService))
        _recurringCenterViewModel = State(initialValue: RecurringCenterViewModel(recurringService: recurringService))
        if let catService = categoryService {
            _categoryViewModel = State(initialValue: CategoryViewModel(categoryService: catService))
        }
        if useFirebase {
            _splitViewModel = State(initialValue: SplitViewModel(service: FirebaseSplitService()))
        }

        monthKey = initialMonth
        self.authService = authService
        self.expensesService = expensesService
        self.recurringService = recurringService
        self.goalsService = goalsService
        self.categoryService = categoryService
        self.profilePhotoService = profilePhotoService
        self.groupPhotoService = groupPhotoService
    }

    var body: some View {
        ZStack {
            SpendWiseUIKitAppearanceUpdater(preference: appAppearancePreference)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

            content
            ToastOverlay(manager: toastManager)
            if showSignatureLaunch {
                SignatureLaunchOverlay {
                    showSignatureLaunch = false
                }
                .zIndex(60)
            }
            if showThemeWash {
                SpendWiseThemeWash()
                    .zIndex(25)
            }
            if isAppLocked {
                appLockOverlay
            }
        }
        .onChange(of: appAppearancePreference) { _, _ in
            // Motion grammar: theme switch = WASH — the new mode sweeps
            // down like light changing in a room (skipped under Reduce
            // Motion inside the component).
            AnalyticsTracker.shared.track(.themeChanged(mode: appAppearancePreference.rawValue))
            guard SpendWiseThemeWash.isEnabled else { return }
            showThemeWash = true
            Task {
                try? await Task.sleep(nanoseconds: UInt64((SpendWiseMotionGrammar.washDuration + 0.25) * 1_000_000_000))
                await MainActor.run { showThemeWash = false }
            }
        }
        .preferredColorScheme(appAppearancePreference.colorScheme)
        .tint(SpendWiseColors.accentPrimary)
        .task {
            await startBootstrap()
        }
        .onAppear {
            SpendWiseUIKitAppearance.apply(appAppearancePreference)
            configureTabBarAppearance()
        }
        .onChange(of: authViewModel.signedInUserId) { _, nextUserId in
            Task {
                await handleAuthChange(nextUserId)
            }
        }
        .onChange(of: budgetAlertPreferences.isEnabled) { _, _ in
            Task {
                await handleBudgetAlertPreferenceChange()
            }
        }
        .onChange(of: budgetAlertPreferences.thresholdAlertsEnabled) { _, _ in
            Task {
                await syncBudgetAlerts()
            }
        }
        .onChange(of: budgetAlertPreferences.forecastAlertsEnabled) { _, _ in
            Task {
                await syncBudgetAlerts()
            }
        }
        .onChange(of: billReminderPreferences.isEnabled) { _, _ in
            Task {
                await handleBillReminderPreferenceChange()
            }
        }
        .onChange(of: billReminderPreferences.daysAhead) { _, _ in
            scheduleBillReminderSync()
        }
        .onChange(of: scenePhase) { _, nextPhase in
            if nextPhase == .background {
                lastBackgroundedAt = Date()
                lockAppIfNeeded()
            }
        }
        .onChange(of: appAppearanceRawValue) { _, _ in
            SpendWiseUIKitAppearance.apply(appAppearancePreference)
            configureTabBarAppearance()
        }
        .onChange(of: colorScheme) { _, _ in
            configureTabBarAppearance()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // Coalesce: skip if we just ran the sweep (e.g. the launch double
            // fire, or a deactivate/activate flap within a couple seconds).
            let now = Date()
            if let last = lastActiveSweepAt, now.timeIntervalSince(last) < 2 { return }
            lastActiveSweepAt = now
            Task {
                await refreshBudgetAlertAuthorization()
                await refreshBillReminderAuthorization()
                await refreshEndOfDayReviewAuthorization()
                await refreshSafeToSpendNudgeAuthorization()
                await refreshWeeklyDigestAuthorization()
                await PushNotificationManager.shared.ensureAuthorizationAndRegister(promptIfNeeded: false)
                await handleDidBecomeActive()
                await refreshDataIfStale()
                await refreshWalletImport()
                await drainSharedActionQueues()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .spendWisePushNavigationRequested)) { note in
            guard let destination = note.userInfo?["destination"] as? String else { return }
            handlePushNavigation(destination)
        }
        .onReceive(NotificationCenter.default.publisher(for: ExpenseMutationCenter.notificationName)) { _ in
            Task {
                await syncBudgetAlerts()
                await syncEndOfDayReviewNotification()
            }
        }
        .sheet(isPresented: $showFirstLaunchOnboarding) {
            NativeFirstLaunchOnboardingView(
                state: firstLaunchOnboardingState,
                onSelectStep: { step in
                    handleFirstLaunchOnboardingStep(step)
                },
                onFinish: {
                    completeFirstLaunchOnboarding(skipped: false)
                },
                onSkip: {
                    completeFirstLaunchOnboarding(skipped: true)
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showEntryComposer) {
            if let userId = activeUserId {
                let isEditing = editingExpense != nil
                let type = editingExpense?.type ?? composerEntryType
                let cats = type == .income
                    ? categoryViewModel?.activeIncomeCategories
                    : categoryViewModel?.activeExpenseCategories

                EntryComposerSheet(
                    entryType: type,
                    mode: isEditing ? .full : .quick,
                    currencyCode: editingExpense?.currency ?? activeProfile?.currency ?? "USD",
                    editingExpense: editingExpense,
                    categories: cats,
                    recurringRules: expensesViewModel.recurringRules,
                    existingExpenses: expensesViewModel.expenses,
                    categoryViewModel: categoryViewModel,
                    userId: userId,
                    onSubmit: { draft in
                        if let expense = editingExpense {
                            let success = await submitEditedEntry(
                                userId: userId,
                                existingExpense: expense,
                                draft: draft
                            )
                            if success {
                                toastManager.show("Entry updated", style: .success)
                            }
                            return success
                        } else {
                            let success = await submitNewEntry(
                                userId: userId,
                                draft: draft,
                                entryType: type
                            )
                            if success {
                                let toast = consumePendingEntryToast(
                                    fallbackMessage: defaultEntryToastMessage(for: draft, entryType: type),
                                    fallbackStyle: .success
                                )
                                toastManager.show(toast.message, style: toast.style)
                            }
                            return success
                        }
                    },
                    onSaveAndAddAnother: isEditing ? nil : { draft in
                        let success = await submitNewEntry(
                            userId: userId,
                            draft: draft,
                            entryType: type
                        )
                        if success {
                            let toast = consumePendingEntryToast(
                                fallbackMessage: defaultEntryToastMessage(for: draft, entryType: type),
                                fallbackStyle: .success
                            )
                            toastManager.show(toast.message, style: toast.style)
                        }
                        return success
                    },
                    onSuggestCategory: { merchant in
                        Self.merchantLearner.suggestion(for: merchant, userId: userId)
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .onDisappear {
                    editingExpense = nil
                }
            }
        }
        .sheet(item: $splittingExpense) { expense in
            // The personal↔Split bridge: composer arrives pre-filled from the
            // personal expense; on save, the share is linked back so budget
            // math counts what the expense cost YOU.
            if let vm = splitViewModel, let userId = activeUserId {
                SplitBridgeComposerSheet(
                    viewModel: vm,
                    userId: userId,
                    currencyCode: activeProfile?.currency ?? "USD",
                    prefill: SplitPrefill(
                        description: expense.cleanedMerchantName,
                        amount: expense.amount,
                        currency: expense.currency
                    ),
                    onAdded: {
                        toastManager.show("Split with friends — your budget now counts your share", style: .success)
                    },
                    onSplitCreated: { share, splitExpenseId in
                        Task {
                            await expensesViewModel.linkExpenseToSplit(
                                userId: userId,
                                expenseId: expense.id,
                                share: share,
                                splitExpenseId: splitExpenseId
                            )
                            await refreshLoadedData()
                        }
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(item: $merchantDetailTarget) { target in
            if let vm = merchantDetailViewModel, let userId = activeUserId {
                MerchantDetailView(
                    merchant: target.name,
                    userId: userId,
                    currencyCode: activeProfile?.currency ?? "USD",
                    viewModel: vm
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showWalletImportInbox) {
            if let userId = activeUserId {
                WalletImportInboxView(
                    viewModel: walletImportViewModel,
                    userId: userId,
                    categories: categoryViewModel?.categories,
                    onApprove: { draft in
                        let success = await submitNewEntry(
                            userId: userId,
                            draft: draft,
                            entryType: draft.type
                        )
                        if success {
                            toastManager.show(
                                draft.type == .income ? "Income added from Wallet" : "Expense added from Wallet",
                                style: .success
                            )
                        }
                        return success
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    // MARK: - Apple Wallet Import (FinanceKit)

    /// Whether this build can offer Wallet import.
    ///
    /// CRITICAL: FinanceKit does NOT throw when the managed entitlement is
    /// missing — `authorizationStatus()` calls `fatalError("Process is not
    /// entitled")` and kills the app. `try?` cannot catch that. So the
    /// feature is opt-in via Info.plist: set `SpendWiseWalletImportEnabled`
    /// to YES only in builds where Apple has granted the FinanceKit
    /// entitlement (see FINANCEKIT_SETUP.md). Until then, no FinanceKit API
    /// is ever touched.
    private static var walletImportFeatureCanBeOffered: Bool {
        #if canImport(FinanceKit)
        guard Bundle.main.object(forInfoDictionaryKey: "SpendWiseWalletImportEnabled") as? Bool == true else {
            return false
        }
        if #available(iOS 17.4, *) { return true }
        #endif
        return false
    }

    private static func makeWalletImportService() -> WalletImportService? {
        #if canImport(FinanceKit)
        guard walletImportFeatureCanBeOffered else { return nil }
        if #available(iOS 17.4, *) {
            return FinanceKitWalletImportService()
        }
        #endif
        return nil
    }

    private func refreshWalletImport() async {
        guard let userId = activeUserId else { return }
        await walletImportViewModel.refresh(userId: userId)
    }

    // MARK: - Merchant Detail

    /// Fresh view model per presentation so a previous merchant's data never
    /// flashes before the new load completes.
    private func presentMerchantDetail(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        merchantDetailViewModel = MerchantDetailViewModel(expensesService: expensesService)
        merchantDetailTarget = MerchantDetailTarget(name: trimmed)
    }

    private func trainMerchantMemory(from expenses: [Expense], userId: String) {
        for expense in expenses where expense.type == .expense {
            let merchantName = MerchantIdentityResolver.identity(for: expense).displayName
            Self.merchantLearner.recordExample(
                merchant: merchantName,
                categoryKey: expense.category,
                userId: userId
            )
        }
    }

    private func recordMerchantCategoryFeedback(
        merchant: String,
        predictedCategory: String?,
        correctedCategory: String,
        userId: String,
        type: EntryType = .expense
    ) {
        let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let corrected = correctedCategory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmedMerchant.isEmpty, !corrected.isEmpty else { return }

        let resolvedMerchant = MerchantIdentityResolver
            .identity(forMerchant: trimmedMerchant, category: corrected, type: type)?
            .displayName ?? trimmedMerchant
        let predicted = predictedCategory?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        // Funnel: did the on-device suggestion land? (No merchant names —
        // privacy contract in AnalyticsEvent.)
        if let predicted, !predicted.isEmpty {
            AnalyticsTracker.shared.track(
                predicted == corrected ? .smartCategoryAccepted : .smartCategoryCorrected
            )
        }

        if let predicted, !predicted.isEmpty, predicted != corrected {
            Self.merchantLearner.recordCorrection(
                merchant: resolvedMerchant,
                predictedCategory: predicted,
                correctedCategory: corrected,
                userId: userId
            )
        } else {
            Self.merchantLearner.recordExample(
                merchant: resolvedMerchant,
                categoryKey: corrected,
                userId: userId
            )
        }
    }

    // MARK: - Shared Action Queues (Siri quick-log + widget bill actions)

    /// Drains entries queued by App Intents (Siri/Shortcuts) and widget
    /// buttons, pushing each through the standard submission paths. Failed
    /// items are re-enqueued so nothing is lost to a transient error.
    private func drainSharedActionQueues() async {
        guard let userId = activeUserId else { return }

        // Quick entries from Siri / Shortcuts
        let quickQueue = SharedActionQueues.quickEntries()
        let entries = quickQueue.drain()
        var addedCount = 0
        for payload in entries {
            var draft = payload.draft()
            if draft.currency.isEmpty {
                draft.currency = activeProfile?.currency ?? "USD"
            }
            // Siri entries often arrive uncategorized — let the on-device
            // learner fill the gap from this user's history.
            if draft.category == "other", !draft.merchant.isEmpty,
               let learned = Self.merchantLearner.suggestion(for: draft.merchant, userId: userId) {
                draft.category = learned.categoryKey
            }
            let success = await submitNewEntry(userId: userId, draft: draft, entryType: draft.type)
            if success {
                addedCount += 1
            } else {
                quickQueue.enqueue(payload)
            }
        }
        if addedCount > 0 {
            toastManager.show(
                addedCount == 1 ? "Added 1 entry from Siri" : "Added \(addedCount) entries from Siri",
                style: .success
            )
        }

        // Bill actions from the widget
        let billQueue = SharedActionQueues.billActions()
        let actions = billQueue.drain()
        var paidCount = 0
        for action in actions {
            let bill = UpcomingBill(
                recurringRuleId: action.ruleId,
                dueDate: action.dueDate,
                amount: action.amount,
                currency: action.currency,
                category: action.category,
                note: action.name
            )
            do {
                try await recurringService.markOccurrencePaid(userId: userId, bill: bill, customAmount: nil)
                paidCount += 1
            } catch {
                if isLikelyOfflineError(error) {
                    billQueue.enqueue(action)
                } else {
                    CrashReporter.shared.record(error, context: "widget.mark_bill_paid")
                    toastManager.show("Couldn't mark \(action.name) as paid", style: .error)
                }
            }
        }
        if paidCount > 0 {
            toastManager.show(
                paidCount == 1 ? "Marked 1 bill paid from the widget" : "Marked \(paidCount) bills paid from the widget",
                style: .success
            )
        }

        if addedCount > 0 || paidCount > 0 {
            await refreshLoadedData()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch stateStore.phase {
        case .authLoading:
            loadingView("Opening SpendWise…")

        case .dataLoading:
            loadingView("Getting your account ready…")

        case .authRequired:
            // Paid developer team: Sign in with Apple is live. Requires the
            // capability on the App ID (Xcode → Signing & Capabilities) and
            // the Apple provider enabled in Firebase Console → Authentication.
            NativeAuthView(viewModel: authViewModel, showsAppleSignIn: true)

        case .ready:
            if isPreparingInitialExperience {
                loadingView("Opening Home…")
            } else {
                VStack(spacing: 0) {
                SyncStatusStrip()
                TabView(selection: $selectedTab) {
                    NativeDashboardView(
                        viewModel: dashboardViewModel,
                        profile: activeProfile,
                        localAvatarData: activeProfilePhotoData,
                        userId: activeUserId ?? "",
                        month: monthKey,
                        onAddExpense: { type in
                            editingExpense = nil
                            composerEntryType = type
                            showEntryComposer = true
                        },
                        onProfileTap: {
                            withAnimation { selectedTab = 3 }
                        },
                        onGoalsTap: {
                            planSegment = .goals
                            withAnimation { selectedTab = 2 }
                        },
                        onBillsTap: {
                            planSegment = .bills
                            withAnimation { selectedTab = 2 }
                        },
                        onBudgetTap: {
                            planSegment = .budget
                            withAnimation { selectedTab = 2 }
                        },
                        walletImportCount: walletImportViewModel.pendingCount,
                        onWalletImportTap: {
                            showWalletImportInbox = true
                        },
                        onMerchantTap: { merchant in
                            presentMerchantDetail(merchant)
                        },
                        // Cross-domain intelligence: aged Split debts join
                        // the "SpendWise noticed" rotation.
                        extraNotices: splitViewModel.map { vm in
                            SpendWiseNoticedCalculator.splitNotices(
                                balances: vm.friendBalances,
                                expenses: vm.expenses,
                                settlements: vm.settlements,
                                currentUid: activeUserId ?? "",
                                currencyCode: activeProfile?.currency ?? "USD"
                            )
                        } ?? [],
                        onOpenSplit: {
                            withAnimation { selectedTab = 4 }
                        }
                    )
                    .onAppear {
                        dashboardViewModel.onBillActionCompleted = {
                            await syncBillReminders()
                        }
                        // CONNECTED ENGINES: projections include the rest of
                        // this month's bills instead of pretending they're ₹0.
                        budgetViewModel.upcomingBillsAmountProvider = { [recurringCenterViewModel] in
                            let calendar = Calendar.current
                            let now = Date()
                            guard let monthEnd = calendar.date(
                                byAdding: .month, value: 1,
                                to: calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
                            ) else { return 0 }
                            return recurringCenterViewModel.upcomingBills
                                .filter { $0.dueDate >= calendar.startOfDay(for: now) && $0.dueDate < monthEnd }
                                .reduce(Decimal.zero) { $0 + $1.amount }
                        }
                        recurringCenterViewModel.onBillActionCompleted = {
                            await syncBillReminders()
                            // Keep the entry composer's rule list honest: it
                            // reads expensesViewModel.recurringRules, which
                            // otherwise goes stale after Bills-tab edits.
                            if let uid = activeUserId {
                                await expensesViewModel.applyRecurringRules(
                                    userId: uid,
                                    rules: recurringCenterViewModel.recurringRules
                                )
                            }
                        }
                        // Bridge lifecycle: when a split record is edited or
                        // deleted, reconcile any linked personal expense so
                        // budgets never count a stale share.
                        splitViewModel?.onSplitRecordChanged = { splitExpenseId, uid, newShare in
                            await SplitLinkReconciler.reconcile(
                                splitExpenseId: splitExpenseId,
                                userId: uid,
                                newShare: newShare
                            )
                            await refreshLoadedData()
                        }
                    }
                    .tabItem {
                        Label("Home", systemImage: "house.fill")
                    }
                    .tag(0)

                    NativeExpensesView(
                        viewModel: expensesViewModel,
                        userId: activeUserId ?? "",
                        currencyCode: activeProfile?.currency ?? "USD",
                        onAddExpense: {
                            editingExpense = nil
                            composerEntryType = .expense
                            showEntryComposer = true
                        },
                        onEditExpense: { expense in
                            editingExpense = expense
                            showEntryComposer = true
                        },
                        // "What IS this expense?" — Budget's voice in the
                        // detail sheet, plus doors to Split and Bills.
                        budgetThread: { expense in
                            guard expense.type == .expense else { return nil }
                            let key = CategoryResolver.key(for: expense)
                            guard let limit = budgetViewModel.budget?.categories.first(where: {
                                $0.key.caseInsensitiveCompare(key) == .orderedSame
                            })?.value, limit > 0 else { return nil }
                            let spent = dashboardViewModel.categoryBreakdown
                                .first(where: { $0.category.caseInsensitiveCompare(key) == .orderedSame })?
                                .amount ?? 0
                            let fraction = NSDecimalNumber(decimal: spent).doubleValue
                                / NSDecimalNumber(decimal: limit).doubleValue
                            let label = CategoryIcon.info(for: key).label
                            return .init(
                                text: "\(label) at \(Int(min(fraction, 9.99) * 100))% of budget",
                                fraction: fraction
                            )
                        },
                        onOpenSplit: {
                            withAnimation { selectedTab = 4 }
                        },
                        onOpenBills: {
                            planSegment = .bills
                            withAnimation { selectedTab = 2 }
                        },
                        onViewMerchant: { merchant in
                            presentMerchantDetail(merchant)
                        },
                        onSplitExpense: splitViewModel != nil ? { expense in
                            splittingExpense = expense
                        } : nil,
                        toastManager: toastManager
                    )
                    .tabItem {
                        Label("Activity", systemImage: "list.bullet.rectangle.fill")
                    }
                    .tag(1)

                    if let splitViewModel {
                        NativeSplitView(
                            viewModel: splitViewModel,
                            userId: activeUserId ?? "",
                            currencyCode: activeProfile?.currency ?? "USD",
                            toastManager: toastManager,
                            openGroupIdRequest: $pendingSplitGroupId,
                            onUploadGroupPhoto: groupPhotoService != nil ? { [groupPhotoService] groupId, jpegData in
                                guard let service = groupPhotoService else {
                                    throw URLError(.unknown)
                                }
                                return try await service.uploadGroupPhoto(groupId: groupId, imageData: jpegData)
                            } : nil
                        )
                        .tabItem {
                            Label("Split", systemImage: "person.2.fill")
                        }
                        .tag(4)
                    }

                    NativePlanView(
                        selectedSegment: $planSegment,
                        status: dashboardViewModel,
                        currencyCode: activeProfile?.currency ?? "USD"
                    ) {
                        NativeBudgetView(
                            viewModel: budgetViewModel,
                            userId: activeUserId ?? "",
                            currencyCode: activeProfile?.currency ?? "USD",
                            toastManager: toastManager,
                            editPresentationToken: budgetEditPresentationToken,
                            goals: goalsViewModel,
                            onBudgetChanged: {
                                Task { await refreshLoadedData() }
                            }
                        )
                    } goals: {
                        NativeGoalsView(
                            viewModel: goalsViewModel,
                            userId: activeUserId ?? "",
                            currencyCode: activeProfile?.currency ?? "USD"
                        )
                    } bills: {
                        NativeBillsView(
                            viewModel: recurringCenterViewModel,
                            userId: activeUserId ?? "",
                            currencyCode: activeProfile?.currency ?? "USD",
                            categories: categoryViewModel?.categories ?? [],
                            addBillPresentationToken: addBillPresentationToken
                        )
                    }
                    .tabItem {
                        Label("Plan", systemImage: "target")
                    }
                    .tag(2)

                    NativeSettingsView(
                        budgetAlerts: budgetAlertPreferences,
                        billReminders: billReminderPreferences,
                        endOfDayReviews: endOfDayReviewPreferences,
                        safeToSpendNudges: safeToSpendNudgePreferences,
                        weeklyDigests: weeklyDigestPreferences,
                        profile: activeProfile,
                        localAvatarData: activeProfilePhotoData,
                        privacyPolicyURL: SpendWisePublicLinks.privacyPolicyURL,
                        supportURL: SpendWisePublicLinks.supportURL,
                        diagnosticsInfo: SpendWiseBuildInfo.diagnosticsInfo,
                        currencyPickerPresentationToken: settingsCurrencyPickerToken,
                        onUpdateProfile: { [authService] displayName, email, currentPassword in
                            guard let userId = activeUserId else {
                                throw NSError(
                                    domain: "SpendWiseNativePrototypeHostView",
                                    code: 400,
                                    userInfo: [NSLocalizedDescriptionKey: "No active account is available right now."]
                                )
                            }
                            let result = try await authService.updateProfile(
                                userId: userId,
                                displayName: displayName,
                                email: email,
                                currentPassword: currentPassword
                            )
                            activeProfile = result.profile
                            AnalyticsTracker.shared.track(.profileUpdated)
                            configureTelemetryUser()
                            await refreshLoadedData()
                            return result
                        },
                        onChangePassword: { [authService] currentPassword, newPassword in
                            try await authService.updatePassword(
                                currentPassword: currentPassword,
                                newPassword: newPassword
                            )
                        },
                        onDeleteAccount: { [authService] credential in
                            guard let userId = activeUserId else { return }
                            try await authService.deleteAccount(
                                userId: userId,
                                credential: credential
                            )
                            try? await authService.signOut()
                            AnalyticsTracker.shared.track(.accountDeleted)
                            CrashReporter.shared.setUser(id: nil, email: nil, currency: nil)
                            await handleAuthChange(nil)
                        },
                        deleteAccountMethod: (authService as? FirebaseAuthService)?
                            .currentAccountIsAppleOnly == true ? .apple : .password,
                        onReportProblem: {
                            if let supportURL = SpendWisePublicLinks.supportURL {
                                UIApplication.shared.open(supportURL)
                            }
                        },
                        appLockAvailable: appLockAvailability.available,
                        appLockEnabled: appLockEnabled,
                        appLockLabel: appLockAvailability.label,
                        onAppLockChange: { enabled in
                            setAppLockEnabled(enabled)
                        },
                        onSignOut: {
                            AnalyticsTracker.shared.track(.signedOut)
                            // Unbind push FIRST (concurrently) — once Firebase
                            // signs out, the device-registration delete is no
                            // longer authorized and would silently fail,
                            // leaving this device receiving the old account's
                            // notifications.
                            Task { await PushNotificationManager.shared.bindUser(nil) }
                            Task {
                                _ = await authViewModel.signOut()
                                // Drive the reset directly. The
                                // signedInUserId onChange can't be relied on:
                                // for sessions restored at launch it was
                                // never set, so nil -> nil fires no change
                                // and the UI would stay on the dashboard.
                                await handleAuthChange(nil)
                            }
                        },
                        onRefresh: {
                            Task { await refreshLoadedData() }
                        },
                        onCurrencyChange: { [authService] newCurrency in
                            Task {
                                guard let userId = activeUserId else { return }
                                do {
                                    try await authService.updateCurrency(userId: userId, currency: newCurrency)
                                    if var profile = activeProfile {
                                        profile.currency = newCurrency
                                        activeProfile = profile
                                    }
                                    AnalyticsTracker.shared.track(.currencyChanged(newCurrency: newCurrency))
                                    configureTelemetryUser()
                                    toastManager.show("Currency updated", style: .success)
                                    await refreshLoadedData()
                                } catch {
                                    CrashReporter.shared.record(error, context: "settings.update_currency")
                                    toastManager.show(userFacingMessage(from: error), style: .error)
                                }
                            }
                        },
                        onPhotoSelected: profilePhotoService != nil ? { [profilePhotoService] jpegData in
                            guard let service = profilePhotoService,
                                  let userId = activeUserId else {
                                throw NSError(
                                    domain: "SpendWiseNativePrototypeHostView",
                                    code: 400,
                                    userInfo: [NSLocalizedDescriptionKey: "Profile photo uploads are not ready in this build."]
                                )
                            }

                            let url = try await service.uploadProfilePhoto(userId: userId, imageData: jpegData)
                            try await service.updatePhotoURL(userId: userId, url: url)
                            if var updatedProfile = activeProfile {
                                updatedProfile.photoURL = url
                                activeProfile = updatedProfile
                            }
                            return url
                        } : nil,
                        onPhotoPreviewChange: { jpegData in
                            activeProfilePhotoData = jpegData
                        },
                        onManageCategories: categoryViewModel != nil ? {
                            showCategoriesSheet = true
                        } : nil,
                        onShowWalletImport: Self.walletImportFeatureCanBeOffered ? {
                            showWalletImportInbox = true
                        } : nil,
                        onEndOfDayReviewChange: { _ in
                            Task { await handleEndOfDayReviewPreferenceChange() }
                        },
                        onSafeToSpendNudgeChange: { _ in
                            Task { await handleSafeToSpendNudgePreferenceChange() }
                        },
                        onWeeklyDigestChange: { _ in
                            Task { await handleWeeklyDigestPreferenceChange() }
                        },
                        pushHealthProvider: {
                            await PushNotificationManager.shared.healthSnapshot()
                        },
                        onSendTestPush: {
                            await PushNotificationManager.shared.sendTestPush()
                        }
                    )
                    .sheet(isPresented: $showCategoriesSheet, onDismiss: {
                        // Propagate category edits to Dashboard and Budget caches
                        Task {
                            if let cats = categoryViewModel?.activeExpenseCategories {
                                budgetViewModel.setCategories(cats)
                            }
                            if let allCats = categoryViewModel?.categories {
                                dashboardViewModel.userCategories = allCats
                                CategoryIcon.userCategories = allCats
                            }
                            if let userId = activeUserId {
                                await budgetViewModel.load(userId: userId)
                                try? await dashboardViewModel.load(
                                    userId: userId,
                                    month: dashboardViewModel.lastMonth,
                                    currencyCode: activeProfile?.currency ?? "USD"
                                )
                            }
                        }
                    }) {
                        if let vm = categoryViewModel, let userId = activeUserId {
                            ManageCategoriesView(viewModel: vm, userId: userId)
                        }
                    }
                    .tabItem {
                        Label("Settings", systemImage: "gearshape.fill")
                    }
                    .tag(3)
                }
                .tint(SpendWiseColors.accentPrimary)
                .toolbarBackground(SpendWiseColors.background, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .onAppear {
                    configureTabBarAppearance()
                }
                // Tab swipe gesture removed — standard iOS tab app behavior
                } // end VStack
            }

        case .error(let message):
            errorView(message)
        }
    }

    private var appLockAvailability: (available: Bool, label: String) {
        let context = LAContext()
        var error: NSError?

        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            let label: String
            switch context.biometryType {
            case .faceID:
                label = "Face ID"
            case .touchID:
                label = "Touch ID"
            #if compiler(>=5.10)
            case .opticID:
                label = "Optic ID"
            #endif
            default:
                label = "Biometrics"
            }
            return (true, label)
        }

        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            return (true, "Device Passcode")
        }

        return (false, "App Lock")
    }

    private func configureTabBarAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(SpendWiseColors.background)

        let normalColor = UIColor(SpendWiseColors.textTertiary)
        let selectedColor = UIColor(SpendWiseColors.accentPrimary)
        for itemAppearance in [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance
        ] {
            itemAppearance.normal.iconColor = normalColor
            itemAppearance.normal.titleTextAttributes = [.foregroundColor: normalColor]
            itemAppearance.selected.iconColor = selectedColor
            itemAppearance.selected.titleTextAttributes = [.foregroundColor: selectedColor]
        }

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    private var firstLaunchOnboardingState: FirstLaunchOnboardingState {
        let snapshot = bootstrapper.snapshot
        let snapshotBudgetAmount = snapshot?.monthlyBudget ?? 0
        return FirstLaunchOnboardingState(
            currencyCode: activeProfile?.currency ?? snapshot?.profile.currency ?? "USD",
            hasBudget: (budgetViewModel.budget?.overall ?? 0) > 0 || snapshotBudgetAmount > 0,
            hasExpense: !expensesViewModel.expenses.isEmpty || (snapshot?.expensesCount ?? 0) > 0,
            hasRecurringBill: recurringCenterViewModel.activeBillsCount > 0 || (snapshot?.recurringCount ?? 0) > 0
        )
    }

    private var firstLaunchOnboardingDefaultsKey: String? {
        guard let userId = activeUserId ?? bootstrapper.snapshot?.userId else { return nil }
        return "spendwise.onboarding.completed.\(userId)"
    }

    private func presentFirstLaunchOnboardingIfNeeded() {
        guard stateStore.phase == .ready, activeUserId != nil else { return }
        guard let key = firstLaunchOnboardingDefaultsKey else { return }
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        if firstLaunchOnboardingState.isComplete {
            UserDefaults.standard.set(true, forKey: key)
            return
        }

        showFirstLaunchOnboarding = true
        AnalyticsTracker.shared.track(.onboardingShown)
    }

    private func completeFirstLaunchOnboarding(skipped: Bool) {
        if let key = firstLaunchOnboardingDefaultsKey {
            UserDefaults.standard.set(true, forKey: key)
        }
        showFirstLaunchOnboarding = false
        AnalyticsTracker.shared.track(.onboardingCompleted(skipped: skipped))
    }

    private func handleFirstLaunchOnboardingStep(_ step: FirstLaunchOnboardingStep) {
        AnalyticsTracker.shared.track(.onboardingStepSelected(step: step.rawValue))
        showFirstLaunchOnboarding = false

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            switch step {
            case .currency:
                selectedTab = 3
                settingsCurrencyPickerToken += 1
            case .budget:
                planSegment = .budget
                selectedTab = 2
                budgetEditPresentationToken += 1
            case .firstExpense:
                selectedTab = 1
                editingExpense = nil
                composerEntryType = .expense
                showEntryComposer = true
            case .recurringBill:
                planSegment = .bills
                selectedTab = 2
                addBillPresentationToken += 1
            }
        }
    }

    private func configureTelemetryUser() {
        CrashReporter.shared.setUser(
            id: activeUserId,
            email: activeProfile?.email,
            currency: activeProfile?.currency
        )
    }

    private var appLockOverlay: some View {
        ZStack {
            Color.black.opacity(0.88)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(SpendWiseFont.scaled(size: 42, weight: .semibold))
                    .foregroundStyle(Color(red: 10/255, green: 132/255, blue: 255/255))

                Text("SpendWise Locked")
                    .font(SpendWiseFont.scaled(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text("Unlock with \(appLockAvailability.label) to continue.")
                    .font(SpendWiseFont.scaled(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)

                if let appLockErrorMessage {
                    Text(appLockErrorMessage)
                        .font(SpendWiseFont.scaled(size: 13, weight: .medium))
                        .foregroundStyle(Color(red: 255/255, green: 159/255, blue: 10/255))
                        .multilineTextAlignment(.center)
                }

                Button {
                    Task { await authenticateAppLock() }
                } label: {
                    HStack(spacing: 8) {
                        if isAuthenticatingAppLock {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.small)
                        }
                        Text(isAuthenticatingAppLock ? "Unlocking…" : "Unlock")
                            .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(minWidth: 140)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(Color(red: 10/255, green: 132/255, blue: 255/255))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isAuthenticatingAppLock)
            }
            .padding(28)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: SpendWiseRadius.xl, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.xl, style: .continuous))
            .padding(.horizontal, 24)
        }
        .transition(.opacity)
    }

    private func setAppLockEnabled(_ enabled: Bool) {
        let availability = appLockAvailability
        guard !enabled || availability.available else {
            appLockEnabled = false
            UserDefaults.standard.set(false, forKey: SpendWiseNativeSecuritySettings.appLockEnabledDefaultsKey)
            return
        }

        appLockEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: SpendWiseNativeSecuritySettings.appLockEnabledDefaultsKey)
        if !enabled {
            shouldRequireUnlockOnActive = false
            isAppLocked = false
            appLockErrorMessage = nil
        }
    }

    private func lockAppIfNeeded() {
        guard appLockEnabled, activeUserId != nil, stateStore.phase == .ready else { return }
        shouldRequireUnlockOnActive = true
        isAppLocked = true
        appLockErrorMessage = nil
    }

    private func handleDidBecomeActive() async {
        guard shouldRequireUnlockOnActive, appLockEnabled, activeUserId != nil, stateStore.phase == .ready else {
            return
        }
        await authenticateAppLock()
    }

    /// Refreshes dashboard and expense data if the app was backgrounded for more than 60 seconds.
    private func refreshDataIfStale() async {
        guard let userId = activeUserId, stateStore.phase == .ready, !isAppLocked else { return }
        guard let bgDate = lastBackgroundedAt, Date().timeIntervalSince(bgDate) > 60 else { return }
        lastBackgroundedAt = nil

        let currency = activeProfile?.currency ?? "USD"

        try? await dashboardViewModel.load(userId: userId, month: monthKey, currencyCode: currency)
        await expensesViewModel.load(userId: userId, month: monthKey)
    }

    private func authenticateAppLock() async {
        guard !isAuthenticatingAppLock else { return }
        let availability = appLockAvailability
        guard availability.available else {
            appLockErrorMessage = "This device can’t unlock SpendWise with \(availability.label)."
            return
        }

        isAuthenticatingAppLock = true
        defer { isAuthenticatingAppLock = false }

        do {
            try await evaluateDeviceOwnerAuthentication(reason: "Unlock SpendWise")
            appLockErrorMessage = nil
            shouldRequireUnlockOnActive = false
            withAnimation(.easeInOut(duration: 0.2)) {
                isAppLocked = false
            }
        } catch {
            appLockErrorMessage = error.localizedDescription
            isAppLocked = true
        }
    }

    private func evaluateDeviceOwnerAuthentication(reason: String) async throws {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"

        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw error ?? NSError(
                domain: "SpendWiseNativePrototypeHostView",
                code: 400,
                userInfo: [NSLocalizedDescriptionKey: "This device cannot verify you right now."]
            )
        }

        try await withCheckedThrowingContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, evaluationError in
                if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: evaluationError ?? NSError(
                        domain: "SpendWiseNativePrototypeHostView",
                        code: 401,
                        userInfo: [NSLocalizedDescriptionKey: "That unlock did not work. Try again."]
                    ))
                }
            }
        }
    }

    private func loadingView(_ message: String) -> some View {
        SpendWiseLaunchView(message: message)
    }

    /// Branded launch / loading screen. A gently breathing logo over a dark
    /// backdrop with a soft accent glow — so the wait reads as intentional and
    /// premium (and any quick load doesn't flash an empty spinner). Purely
    /// visual: it shows exactly while bootstrap runs, with no artificial delay.
    private struct SpendWiseLaunchView: View {
        let message: String
        @State private var appeared = false
        @State private var pulse = false

        private let accent = Color(red: 10/255, green: 132/255, blue: 255/255)

        var body: some View {
            ZStack {
                Color.black.ignoresSafeArea()

                RadialGradient(
                    colors: [accent.opacity(0.22), .clear],
                    center: .center,
                    startRadius: 4,
                    endRadius: 340
                )
                .ignoresSafeArea()
                .opacity(pulse ? 0.95 : 0.5)

                VStack {
                    Spacer()

                    Image("LaunchLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 112, height: 112)
                        .scaleEffect(appeared ? (pulse ? 1.04 : 0.97) : 0.82)
                        .opacity(appeared ? 1 : 0)
                        .shadow(color: accent.opacity(0.35), radius: 26, y: 10)

                    Spacer()

                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(.white.opacity(0.7))
                            .controlSize(.small)
                        Text(message)
                            .font(SpendWiseFont.scaled(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                            .contentTransition(.opacity)
                    }
                    .padding(.bottom, 52)
                }
            }
            .onAppear {
                withAnimation(.easeOut(duration: 0.5)) { appeared = true }
                withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) { pulse = true }
            }
        }
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(SpendWiseFont.scaled(size: 40))
                .foregroundStyle(Color(red: 255/255, green: 159/255, blue: 10/255))

            Text(Strings.Auth.somethingWentWrong)
                .font(SpendWiseFont.scaled(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text(message)
                .font(SpendWiseFont.scaled(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)

            Button {
                Task { await startBootstrap() }
            } label: {
                Text(Strings.Common.tryAgain)
                    .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color(red: 10/255, green: 132/255, blue: 255/255))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
        .padding(24)
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }

    private func startBootstrap() async {
        isPreparingInitialExperience = true
        await startupCoordinator.start(month: monthKey)
        guard stateStore.phase == .ready, let snapshot = bootstrapper.snapshot else {
            isPreparingInitialExperience = false
            return
        }
        primeSession(from: snapshot)
        isPreparingInitialExperience = false
        presentFirstLaunchOnboardingIfNeeded()
        scheduleStartupHydration()
    }

    private func handleAuthChange(_ userId: String?) async {
        guard userId != nil else {
            // Fire-and-forget: device-registration cleanup is network work
            // and must never delay flipping the UI back to the auth screen.
            Task { await PushNotificationManager.shared.bindUser(nil) }
            activeUserId = nil
            activeProfile = nil
            activeProfilePhotoData = nil
            startupHydrationTask?.cancel()
            startupHydrationTask = nil
            CrashReporter.shared.setUser(id: nil, email: nil, currency: nil)
            shouldRequireUnlockOnActive = false
            isAppLocked = false
            appLockErrorMessage = nil
            isPreparingInitialExperience = false
            stateStore.setPhase(.authRequired)
            #if canImport(SpendWiseNativeCore)
            await BudgetAlertNotificationScheduler.shared.clearPendingBudgetAlerts()
            await BillReminderNotificationScheduler.shared.clearPendingReminders()
            await EndOfDayReviewNotificationScheduler.shared.clearPendingReviewNotifications()
            // Never leave the previous user's finances on the Home Screen
            // widget, and drop any queued widget actions so they can't land
            // in the next account.
            WidgetDataWriter.clear()
            // Detach the cashflow memory so the next account starts from
            // its OWN profile, not the previous user's paydays.
            await CashflowMemoryStore.shared.configure(userId: nil)
            #endif
            return
        }

        isPreparingInitialExperience = true
        await startupCoordinator.start(month: monthKey)
        guard stateStore.phase == .ready, let snapshot = bootstrapper.snapshot else {
            isPreparingInitialExperience = false
            return
        }
        primeSession(from: snapshot)
        isPreparingInitialExperience = false
        presentFirstLaunchOnboardingIfNeeded()
        scheduleStartupHydration()
    }

    private func primeSession(from snapshot: StartupSnapshot) {
        activeUserId = snapshot.userId
        activeProfile = snapshot.profile
        activeProfilePhotoData = nil
        configureTelemetryUser()
        // Cashflow memory belongs to the ACCOUNT: attach the signed-in
        // user's profile (local cache instantly, cloud reconcile behind it).
        Task {
            await CashflowMemoryStore.shared.configure(
                userId: snapshot.userId,
                syncService: FirebaseCashflowService()
            )
        }
    }

    private func scheduleStartupHydration() {
        startupHydrationTask?.cancel()
        startupHydrationTask = Task {
            await refreshLoadedData()
            // Cold-launch ordering fix: `didBecomeActive` fires BEFORE auth
            // completes, so its queue drain bails on a nil user and never
            // retries. Drain again now that the session is ready — this is
            // what actually lands Siri/Shortcuts entries (and widget bill
            // actions) on a fresh launch.
            //
            // These three are independent — run them concurrently.
            async let drain: Void = drainSharedActionQueues()
            async let wallet: Void = refreshWalletImport()
            // Load Split early so the tab badge can show waiting friend
            // requests without the user ever opening the tab.
            async let split: Void = { [splitViewModel, activeUserId] in
                if let splitViewModel, let userId = activeUserId {
                    await splitViewModel.load(userId: userId)
                }
            }()
            await drain
            await wallet
            await split
        }
    }

    private func refreshLoadedData() async {
        guard let snapshot = bootstrapper.snapshot else { return }
        primeSession(from: snapshot)

        let userId = snapshot.userId
        let month = snapshot.month
        let currency = activeProfile?.currency ?? snapshot.profile.currency

        // ---- PHASE 1: CONTENT FIRST, IN PARALLEL ----
        //
        // Everything the user can SEE starts loading immediately and
        // concurrently — one network round-trip of wall time instead of
        // six in a row. The old ordering ran push registration, permission
        // prompts, profile fetch, and category maintenance BEFORE the first
        // content byte, which is why launch sat on empty states until a
        // manual refresh. Chores now run in Phase 2, after first paint.
        var didHavePartialFailure = false

        async let refreshedProfile: UserProfile? = { [authService] in
            try? await authService.loadProfile(userId: userId)
        }()
        async let categoriesLoad: Void = { [categoryViewModel] in
            await categoryViewModel?.load(userId: userId)
        }()
        async let dashboardFailed: Bool = { [dashboardViewModel] in
            do {
                try await dashboardViewModel.load(
                    userId: userId,
                    month: month,
                    currencyCode: currency
                )
                return false
            } catch {
                CrashReporter.shared.record(error, context: "startup.load_dashboard")
                return true
            }
        }()
        async let expensesLoad: Void = { [expensesViewModel] in
            _ = await expensesViewModel.load(userId: userId, month: month)
        }()
        async let recurringLoad: Void = { [recurringCenterViewModel] in
            await recurringCenterViewModel.load(userId: userId)
        }()
        async let budgetLoad: Void = { [budgetViewModel] in
            await budgetViewModel.load(userId: userId)
        }()
        async let goalsLoad: Void = { [goalsViewModel] in
            await goalsViewModel.load(userId: userId)
        }()

        if await dashboardFailed { didHavePartialFailure = true }
        await categoriesLoad
        await expensesLoad
        await recurringLoad
        await budgetLoad
        await goalsLoad

        if let fresh = await refreshedProfile {
            activeProfile = fresh
            configureTelemetryUser()
        } else {
            didHavePartialFailure = true
        }
        activeProfilePhotoData = nil

        // Wire category metadata into the screens that annotate with it.
        if let cats = categoryViewModel?.activeExpenseCategories {
            budgetViewModel.setCategories(cats)
        }
        if let allCats = categoryViewModel?.categories {
            dashboardViewModel.userCategories = allCats
            CategoryIcon.userCategories = allCats
        }

        trainMerchantMemory(from: expensesViewModel.expenses, userId: userId)

        if categoryViewModel?.errorMessage != nil
            || expensesViewModel.errorMessage != nil
            || recurringCenterViewModel.errorMessage != nil
            || budgetViewModel.errorMessage != nil
            || goalsViewModel.errorMessage != nil {
            didHavePartialFailure = true
        }
        if didHavePartialFailure {
            toastManager.show(Strings.Dashboard.partialRefreshFailed, style: .info)
        }

        // ---- PHASE 2: CHORES (after first paint) ----
        //
        // Nothing here changes what's on screen right now; none of it may
        // delay content. Permission prompts included — they read better over
        // a populated dashboard anyway.
        await refreshBudgetAlertAuthorization()
        await refreshBillReminderAuthorization()
        await refreshEndOfDayReviewAuthorization()
        await PushNotificationManager.shared.bindUser(userId)
        // Prompt for push permission once after sign-in. Without this, a user who
        // never enabled a local-notification feature (budget/bill/end-of-day) stays
        // at .notDetermined forever, never registers for APNs, and their device doc
        // is saved with pushEnabled=false — so Split push (and everything else) is
        // silently never delivered. iOS only shows the prompt while status is
        // .notDetermined, so this is effectively a one-time ask.
        await PushNotificationManager.shared.ensureAuthorizationAndRegister(promptIfNeeded: true)

        // First-run seeding / migrations. If they ran, categories may have
        // changed — reload once so a brand-new account sees its defaults.
        _ = await prepareStartupMaintenance(userId: userId)
        if categoryViewModel?.categories.isEmpty ?? false {
            await categoryViewModel?.load(userId: userId)
            if let cats = categoryViewModel?.activeExpenseCategories {
                budgetViewModel.setCategories(cats)
            }
            if let allCats = categoryViewModel?.categories {
                dashboardViewModel.userCategories = allCats
                CategoryIcon.userCategories = allCats
            }
        }

        await syncBudgetAlerts()
        await syncBillReminders()
        await syncEndOfDayReviewNotification()
        await syncSafeToSpendNudge()
        await syncWeeklyDigest()
        if firstLaunchOnboardingState.isComplete,
           !showFirstLaunchOnboarding,
           let key = firstLaunchOnboardingDefaultsKey,
           !UserDefaults.standard.bool(forKey: key) {
            completeFirstLaunchOnboarding(skipped: false)
        }
    }

    private func prepareStartupMaintenance(userId: String) async -> Bool {
        var didFail = false
        do {
            try await categoryService?.seedDefaultCategories(userId: userId)
        } catch {
            didFail = true
        }
        do {
            try await categoryMigration?.migrateIfNeeded(userId: userId)
        } catch {
            didFail = true
        }
        await MerchantMigration.runIfNeeded(userId: userId)
        return didFail
    }

    private func submitNewEntry(
        userId: String,
        draft: ExpenseDraft,
        entryType: EntryType
    ) async -> Bool {
        pendingEntryToast = nil
        var draftToSave = draft
        var createdRecurringRuleId: String?
        var createdRecurringRule: RecurringRule?

        if entryType == .expense,
           draft.isRecurring,
           let frequency = draft.recurringFrequency {
            let ruleId = UUID().uuidString
            let rule = RecurringRule(
                id: ruleId,
                userId: userId,
                note: recurringRuleTitle(for: draft),
                amount: draft.amount,
                category: draft.category,
                categoryId: draft.categoryId,
                currency: draft.currency,
                frequency: frequency,
                startDate: draft.date,
                isActive: true,
                createdAt: Date()
            )
            do {
                try await recurringService.createRecurringRule(userId: userId, rule: rule)
                // The expense being saved IS this rule's first occurrence.
                // Mark it covered before bills recalculate, so the Bills tab
                // never shows it as due and auto-post never doubles it.
                try? await recurringService.recordOccurrenceCovered(
                    userId: userId,
                    recurringRuleId: ruleId,
                    dueDate: draft.date
                )
                await recurringCenterViewModel.applyCreatedRule(rule)
                await expensesViewModel.applyRecurringRules(
                    userId: userId,
                    rules: recurringCenterViewModel.recurringRules
                )
                createdRecurringRuleId = ruleId
                createdRecurringRule = rule
                draftToSave.recurringId = ruleId
                draftToSave.recurringOccurrenceKey =
                    "\(ruleId):\(DayKeyFormatter.dayKey(for: draft.date))"
            } catch {
                if isLikelyOfflineError(error) {
                    draftToSave.isRecurring = false
                    draftToSave.recurringFrequency = nil
                    draftToSave.recurringId = nil
                    draftToSave.recurringOccurrenceKey = nil
                    pendingEntryToast = PendingEntryToast(
                        message: "Expense saved offline. Add the recurring bill when you're back online.",
                        style: .info
                    )
                } else {
                    toastManager.show(userFacingMessage(from: error), style: .error)
                    return false
                }
            }
        }

        let merchantForFeedback = draftToSave.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let predictedCategory = merchantForFeedback.isEmpty
            ? nil
            : Self.merchantLearner.suggestion(for: merchantForFeedback, userId: userId)?.categoryKey

        let success = await expensesViewModel.addExpense(userId: userId, draft: draftToSave)
        guard success else {
            if let createdRecurringRuleId {
                _ = await recurringCenterViewModel.deleteRule(userId: userId, ruleId: createdRecurringRuleId)
            }
            return false
        }

        // FIRST-RUN WARMTH: the very first entry EVER is a moment, not a row.
        // The DROP animation lands it, the streak flame lights at 1 (via
        // advanceStreak below), and this toast frames what just started.
        // `lastLogDate == nil` is true only before the first-ever log (web
        // included); the defaults flag keeps it once-per-device even if the
        // profile is stale.
        if activeProfile?.lastLogDate == nil,
           !UserDefaults.standard.bool(forKey: SpendWiseFirstRunMoments.firstEntryShownKey) {
            UserDefaults.standard.set(true, forKey: SpendWiseFirstRunMoments.firstEntryShownKey)
            pendingEntryToast = PendingEntryToast(
                message: "Day 1 🔥 — your dashboard builds itself from here",
                style: .success
            )
        }

        if pendingEntryToast == nil {
            pendingEntryToast = PendingEntryToast(
                message: defaultEntryToastMessage(for: draftToSave, entryType: entryType),
                style: .success
            )
        }
        schedulePostEntrySync(recurringChanged: createdRecurringRule != nil)

        // Every confirmed merchant→category pairing trains the on-device
        // suggestion model (manual entries, Siri drains, Wallet approvals
        // all funnel through here).
        recordMerchantCategoryFeedback(
            merchant: merchantForFeedback,
            predictedCategory: predictedCategory,
            correctedCategory: draftToSave.category,
            userId: userId,
            type: entryType
        )

        // Streak: every successful log (manual, Siri, widget, Wallet — they
        // all funnel through here) counts toward today.
        advanceStreak(userId: userId)
        return true
    }

    /// Advances the logging streak, updates the in-memory profile so the
    /// Home chip moves instantly, and persists to the user doc. Same-day
    /// repeat logs are a no-op — one write per day, maximum.
    private func advanceStreak(userId: String) {
        guard var profile = activeProfile, profile.id == userId else { return }
        if let last = profile.lastLogDate, Calendar.current.isDateInToday(last),
           profile.currentStreak > 0 {
            return
        }
        let next = StreakCalculator.advance(
            StreakState(
                currentStreak: profile.currentStreak,
                longestStreak: profile.longestStreak,
                lastLogDate: profile.lastLogDate
            )
        )
        profile.currentStreak = next.currentStreak
        profile.longestStreak = next.longestStreak
        profile.lastLogDate = next.lastLogDate
        activeProfile = profile
        AnalyticsTracker.shared.track(.streakDayCompleted(
            length: next.currentStreak,
            isRecord: next.currentStreak > 1 && next.currentStreak >= next.longestStreak
        ))
        Task { [authService] in
            try? await authService.updateStreak(userId: userId, streak: next)
        }
    }

    private func submitEditedEntry(
        userId: String,
        existingExpense: Expense,
        draft: ExpenseDraft
    ) async -> Bool {
        var patch = ExpensePatch(
            amount: draft.amount,
            amountHome: draft.amountHome,
            exchangeRate: draft.exchangeRate,
            category: draft.category,
            categoryId: draft.categoryId,
            note: draft.note,
            merchant: draft.merchant.isEmpty ? nil : draft.merchant,
            date: draft.date,
            currency: draft.currency,
            type: draft.type,
            isRecurring: draft.type == .expense ? draft.isRecurring : false
        )

        guard draft.type == .expense else {
            let success = await expensesViewModel.updateExpense(
                userId: userId,
                expenseId: existingExpense.id,
                patch: patch
            )
            if success {
                schedulePostEntrySync(recurringChanged: false)
            }
            return success
        }

        let existingRule = await recurringRule(for: userId, recurringId: existingExpense.recurringId)
        var createdRuleId: String?
        var deletedRuleForRollback: RecurringRule?
        var updatedRuleRollback: RecurringRule?

        do {
            let feedbackMerchant = draft.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? existingExpense.cleanedMerchantName
                : draft.merchant
            let existingIdentity = MerchantIdentityResolver.identity(for: existingExpense)
            let updatedIdentity = MerchantIdentityResolver.identity(
                forMerchant: feedbackMerchant,
                category: draft.category,
                type: draft.type
            )
            let predictedCategory: String? = {
                guard draft.type == .expense else { return nil }
                let normalizedExistingCategory = existingExpense.category
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                let normalizedDraftCategory = draft.category
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                if normalizedExistingCategory != normalizedDraftCategory,
                   (updatedIdentity?.id ?? existingIdentity.id) == existingIdentity.id {
                    return existingExpense.category
                }
                return Self.merchantLearner.suggestion(for: feedbackMerchant, userId: userId)?.categoryKey
            }()

            if draft.isRecurring {
                let resolvedFrequency = draft.recurringFrequency ?? existingRule?.frequency
                guard let resolvedFrequency else {
                    toastManager.show("This bill's schedule is still loading. Choose a frequency or try again in a moment.", style: .error)
                    return false
                }
                let ruleTitle = recurringRuleTitle(for: draft)

                if let ruleId = existingExpense.recurringId {
                    let updatedRule = RecurringRule(
                        id: ruleId,
                        userId: userId,
                        note: ruleTitle,
                        amount: draft.amount,
                        category: draft.category,
                        categoryId: draft.categoryId,
                        currency: draft.currency,
                        frequency: resolvedFrequency,
                        startDate: draft.date,
                        isActive: true,
                        createdAt: existingRule?.createdAt
                    )
                    if let existingRule {
                        updatedRuleRollback = existingRule
                    }
                    try await recurringService.updateRecurringRule(userId: userId, rule: updatedRule)
                    try? await recurringService.recordOccurrenceCovered(
                        userId: userId,
                        recurringRuleId: ruleId,
                        dueDate: draft.date
                    )
                    await recurringCenterViewModel.applyUpdatedRule(updatedRule)
                    patch.recurringId = ruleId
                    patch.recurringOccurrenceKey =
                        "\(ruleId):\(DayKeyFormatter.dayKey(for: draft.date))"
                } else {
                    let ruleId = UUID().uuidString
                    let newRule = RecurringRule(
                        id: ruleId,
                        userId: userId,
                        note: ruleTitle,
                        amount: draft.amount,
                        category: draft.category,
                        categoryId: draft.categoryId,
                        currency: draft.currency,
                        frequency: resolvedFrequency,
                        startDate: draft.date,
                        isActive: true,
                        createdAt: Date()
                    )
                    try await recurringService.createRecurringRule(userId: userId, rule: newRule)
                    // The edited expense already covers this rule's first
                    // occurrence — claim it so auto-post and the Bills tab
                    // don't create a twin.
                    try? await recurringService.recordOccurrenceCovered(
                        userId: userId,
                        recurringRuleId: ruleId,
                        dueDate: draft.date
                    )
                    await recurringCenterViewModel.applyCreatedRule(newRule)
                    createdRuleId = ruleId
                    patch.recurringId = ruleId
                    patch.recurringOccurrenceKey =
                        "\(ruleId):\(DayKeyFormatter.dayKey(for: draft.date))"
                }
            } else {
                patch.recurringId = nil
                if let existingRecurringId = existingExpense.recurringId {
                    if let existingRule {
                        deletedRuleForRollback = existingRule
                    }
                    try await recurringService.deleteRecurringRule(userId: userId, ruleId: existingRecurringId)
                    await recurringCenterViewModel.applyDeletedRule(userId: userId, ruleId: existingRecurringId)
                }
            }

            let success = await expensesViewModel.updateExpense(
                userId: userId,
                expenseId: existingExpense.id,
                patch: patch
            )

            if success {
                await expensesViewModel.applyRecurringRules(
                    userId: userId,
                    rules: recurringCenterViewModel.recurringRules
                )
                schedulePostEntrySync(recurringChanged: draft.isRecurring || existingExpense.recurringId != nil)
                // Category edits are the highest-value training signal —
                // they're explicit corrections.
                recordMerchantCategoryFeedback(
                    merchant: feedbackMerchant,
                    predictedCategory: predictedCategory,
                    correctedCategory: draft.category,
                    userId: userId,
                    type: draft.type
                )
                return true
            }

            if let createdRuleId {
                try? await recurringService.deleteRecurringRule(userId: userId, ruleId: createdRuleId)
                await recurringCenterViewModel.applyDeletedRule(userId: userId, ruleId: createdRuleId)
            }
            if let deletedRuleForRollback {
                try? await recurringService.createRecurringRule(userId: userId, rule: deletedRuleForRollback)
                await recurringCenterViewModel.applyCreatedRule(deletedRuleForRollback)
            }
            if let updatedRuleRollback {
                try? await recurringService.updateRecurringRule(userId: userId, rule: updatedRuleRollback)
                await recurringCenterViewModel.applyUpdatedRule(updatedRuleRollback)
            }
            return false
        } catch {
            if let createdRuleId {
                try? await recurringService.deleteRecurringRule(userId: userId, ruleId: createdRuleId)
                await recurringCenterViewModel.applyDeletedRule(userId: userId, ruleId: createdRuleId)
            }
            if let deletedRuleForRollback {
                try? await recurringService.createRecurringRule(userId: userId, rule: deletedRuleForRollback)
                await recurringCenterViewModel.applyCreatedRule(deletedRuleForRollback)
            }
            if let updatedRuleRollback {
                try? await recurringService.updateRecurringRule(userId: userId, rule: updatedRuleRollback)
                await recurringCenterViewModel.applyUpdatedRule(updatedRuleRollback)
            }
            toastManager.show(error.localizedDescription, style: .error)
            return false
        }
    }

    private func recurringRuleTitle(for draft: ExpenseDraft) -> String {
        let merchant = draft.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if !merchant.isEmpty {
            return merchant
        }

        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            return note
        }

        let fallback = draft.category.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "Recurring Bill" : fallback
    }

    private func recurringRule(
        for userId: String,
        recurringId: String?
    ) async -> RecurringRule? {
        guard let recurringId, !recurringId.isEmpty else { return nil }
        if let cached = expensesViewModel.recurringRules.first(where: { $0.id == recurringId }) {
            return cached
        }
        return try? await recurringService
            .recurringRules(userId: userId)
            .first(where: { $0.id == recurringId })
    }

    private func defaultEntryToastMessage(for draft: ExpenseDraft, entryType: EntryType) -> String {
        if entryType == .income {
            return "Income added"
        }
        return draft.isRecurring ? "Expense and recurring bill added" : "Expense added"
    }

    private func schedulePostEntrySync(recurringChanged: Bool) {
        Task {
            if recurringChanged {
                await syncBillReminders()
            }
            await syncEndOfDayReviewNotification()
        }
    }

    private func consumePendingEntryToast(
        fallbackMessage: String,
        fallbackStyle: ToastStyle
    ) -> PendingEntryToast {
        defer { pendingEntryToast = nil }
        return pendingEntryToast ?? PendingEntryToast(message: fallbackMessage, style: fallbackStyle)
    }

    private func userFacingMessage(from error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }

        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "SpendWise could not finish that update. Try again in a moment." : fallback
    }

    private func isLikelyOfflineError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            let offlineCodes: Set<Int> = [
                NSURLErrorNotConnectedToInternet,
                NSURLErrorNetworkConnectionLost,
                NSURLErrorCannotFindHost,
                NSURLErrorCannotConnectToHost,
                NSURLErrorDNSLookupFailed,
                NSURLErrorTimedOut
            ]
            if offlineCodes.contains(nsError.code) {
                return true
            }
        }

        let message = nsError.localizedDescription.lowercased()
        return message.contains("offline")
            || message.contains("network")
            || message.contains("internet")
    }

    private func refreshBudgetAlertAuthorization() async {
        #if canImport(SpendWiseNativeCore)
        let status = await BudgetAlertNotificationScheduler.shared.authorizationStatus()
        await MainActor.run {
            let message = status == .denied
                ? "Turn notifications back on in iPhone Settings if you want budget alerts."
                : "Alerts are scheduled on this device from your latest loaded month."
            budgetAlertPreferences.updateAuthorizationStatus(status, message: message)
        }
        #endif
    }

    private func handleBudgetAlertPreferenceChange() async {
        #if canImport(SpendWiseNativeCore)
        let status: BudgetAlertAuthorizationStatus
        if budgetAlertPreferences.isEnabled {
            status = await BudgetAlertNotificationScheduler.shared.requestAuthorizationIfNeeded()
        } else {
            status = await BudgetAlertNotificationScheduler.shared.authorizationStatus()
        }

        await MainActor.run {
            let message = status == .denied
                ? "Budget alerts are off in iPhone Settings. Turn notifications on there to use them."
                : "Budget alerts use the latest month saved on this device."
            budgetAlertPreferences.updateAuthorizationStatus(status, message: message)
            if budgetAlertPreferences.isEnabled && !status.isAuthorized {
                budgetAlertPreferences.isEnabled = false
            }
        }

        if !budgetAlertPreferences.isEnabled {
            if status == .denied {
                toastManager.show("Turn on notifications in iPhone Settings to use budget alerts.", style: .error)
            }
            await BudgetAlertNotificationScheduler.shared.clearPendingBudgetAlerts()
            return
        }

        if status.isAuthorized {
            await PushNotificationManager.shared.ensureAuthorizationAndRegister(promptIfNeeded: false)
            toastManager.show("Budget alerts enabled", style: .success)
            await syncBudgetAlerts()
        }
        #endif
    }

    private func refreshBillReminderAuthorization() async {
        #if canImport(SpendWiseNativeCore)
        let status = await BillReminderNotificationScheduler.shared.authorizationStatus()
        await MainActor.run {
            let message = status == .denied
                ? "Turn notifications back on in iPhone Settings to receive recurring bill reminders."
                : "Bill reminders include quick actions to mark paid, snooze, or skip this month."
            billReminderPreferences.updateAuthorizationStatus(status, message: message)
        }
        #endif
    }

    private func handleBillReminderPreferenceChange() async {
        #if canImport(SpendWiseNativeCore)
        let status: BillReminderAuthorizationStatus
        if billReminderPreferences.isEnabled {
            status = await BillReminderNotificationScheduler.shared.requestAuthorizationIfNeeded()
        } else {
            status = await BillReminderNotificationScheduler.shared.authorizationStatus()
        }

        await MainActor.run {
            let message = status == .denied
                ? "Bill reminders are off in iPhone Settings. Turn notifications on there to use them."
                : "Bill reminders are ready with actions to mark paid, snooze, or skip."
            billReminderPreferences.updateAuthorizationStatus(status, message: message)
            if billReminderPreferences.isEnabled && !status.isAuthorized {
                billReminderPreferences.isEnabled = false
            }
        }

        if !billReminderPreferences.isEnabled {
            if status == .denied {
                toastManager.show("Turn on notifications in iPhone Settings to use bill reminders.", style: .error)
            }
            await BillReminderNotificationScheduler.shared.clearPendingReminders()
            return
        }

        if status.isAuthorized {
            await PushNotificationManager.shared.ensureAuthorizationAndRegister(promptIfNeeded: false)
            toastManager.show("Bill reminders enabled", style: .success)
            await syncBillReminders()
        }
        #endif
    }

    private func refreshEndOfDayReviewAuthorization() async {
        #if canImport(SpendWiseNativeCore)
        let status = await EndOfDayReviewNotificationScheduler.shared.authorizationStatus()
        await MainActor.run {
            let message = status == .denied
                ? "Turn notifications back on in iPhone Settings to receive daily reviews."
                : "Daily reviews are scheduled from today's latest SpendWise activity."
            endOfDayReviewPreferences.updateAuthorizationStatus(status, message: message)
        }
        #endif
    }

    private func handleEndOfDayReviewPreferenceChange() async {
        #if canImport(SpendWiseNativeCore)
        let status: BudgetAlertAuthorizationStatus
        if endOfDayReviewPreferences.isEnabled {
            status = await EndOfDayReviewNotificationScheduler.shared.requestAuthorizationIfNeeded()
        } else {
            status = await EndOfDayReviewNotificationScheduler.shared.authorizationStatus()
        }

        await MainActor.run {
            let message = status == .denied
                ? "Daily reviews are off in iPhone Settings. Turn notifications on there to use them."
                : "Daily reviews will ask what SpendWise may have missed each evening."
            endOfDayReviewPreferences.updateAuthorizationStatus(status, message: message)
            if endOfDayReviewPreferences.isEnabled && !status.isAuthorized {
                endOfDayReviewPreferences.isEnabled = false
            }
        }

        if !endOfDayReviewPreferences.isEnabled {
            if status == .denied {
                toastManager.show("Turn on notifications in iPhone Settings to use daily reviews.", style: .error)
            }
            await EndOfDayReviewNotificationScheduler.shared.clearPendingReviewNotifications()
            return
        }

        if status.isAuthorized {
            toastManager.show("Daily review notification enabled", style: .success)
            await syncEndOfDayReviewNotification()
        }
        #endif
    }

    private func syncBudgetAlerts() async {
        #if canImport(SpendWiseNativeCore)
        guard budgetAlertPreferences.isEnabled else {
            await BudgetAlertNotificationScheduler.shared.clearPendingBudgetAlerts()
            return
        }

        let insights = dashboardViewModel.budgetInsights ?? budgetViewModel.insights
        let currencyCode = activeProfile?.currency ?? "USD"
        let activeMonth = dashboardViewModel.budgetInsights?.month ?? budgetViewModel.insights?.month ?? monthKey

        await BudgetAlertNotificationScheduler.shared.syncAlerts(
            month: activeMonth,
            currencyCode: currencyCode,
            insights: insights,
            preferences: budgetAlertPreferences.snapshot
        )
        #endif
    }

    private func scheduleBillReminderSync() {
        billReminderSyncTask?.cancel()
        billReminderSyncTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            await syncBillReminders()
        }
    }

    private func syncBillReminders() async {
        #if canImport(SpendWiseNativeCore)
        guard billReminderPreferences.isEnabled else {
            await BillReminderNotificationScheduler.shared.clearPendingReminders()
            return
        }
        guard let userId = activeUserId else {
            await BillReminderNotificationScheduler.shared.clearPendingReminders()
            return
        }

        await BillReminderNotificationScheduler.shared.syncReminders(
            userId: userId,
            bills: dashboardViewModel.upcomingBills,
            preferences: billReminderPreferences.snapshot
        )
        #endif
    }

    private func syncEndOfDayReviewNotification() async {
        #if canImport(SpendWiseNativeCore)
        guard endOfDayReviewPreferences.isEnabled else {
            await EndOfDayReviewNotificationScheduler.shared.clearPendingReviewNotifications()
            return
        }
        guard activeUserId != nil else {
            await EndOfDayReviewNotificationScheduler.shared.clearPendingReviewNotifications()
            return
        }

        await EndOfDayReviewNotificationScheduler.shared.syncReviewNotification(
            snapshot: dashboardViewModel.endOfDayReviewSnapshot(
                currencyCode: activeProfile?.currency ?? "USD"
            ),
            preferences: endOfDayReviewPreferences.snapshot
        )
        #endif
    }

    // MARK: - Safe-to-spend nudge

    private func refreshSafeToSpendNudgeAuthorization() async {
        #if canImport(SpendWiseNativeCore)
        let status = await SafeToSpendNudgeScheduler.shared.authorizationStatus()
        await MainActor.run {
            let message = status == .denied
                ? "Turn notifications back on in iPhone Settings to get your daily safe-to-spend nudge."
                : "A morning nudge shows what you can spend today and stay on track."
            safeToSpendNudgePreferences.updateAuthorizationStatus(status, message: message)
        }
        #endif
    }

    private func handleSafeToSpendNudgePreferenceChange() async {
        #if canImport(SpendWiseNativeCore)
        let status: BudgetAlertAuthorizationStatus
        if safeToSpendNudgePreferences.isEnabled {
            status = await SafeToSpendNudgeScheduler.shared.requestAuthorizationIfNeeded()
        } else {
            status = await SafeToSpendNudgeScheduler.shared.authorizationStatus()
        }

        await MainActor.run {
            let message = status == .denied
                ? "Daily nudges are off in iPhone Settings. Turn notifications on there to use them."
                : "You'll get a morning nudge with today's safe-to-spend amount."
            safeToSpendNudgePreferences.updateAuthorizationStatus(status, message: message)
            if safeToSpendNudgePreferences.isEnabled && !status.isAuthorized {
                safeToSpendNudgePreferences.isEnabled = false
            }
        }

        if !safeToSpendNudgePreferences.isEnabled {
            if status == .denied {
                toastManager.show("Turn on notifications in iPhone Settings to use the daily nudge.", style: .error)
            }
            await SafeToSpendNudgeScheduler.shared.clearPendingNudges()
            return
        }

        if status.isAuthorized {
            toastManager.show("Daily safe-to-spend nudge enabled", style: .success)
            await syncSafeToSpendNudge()
        }
        #endif
    }

    private func syncSafeToSpendNudge() async {
        #if canImport(SpendWiseNativeCore)
        guard safeToSpendNudgePreferences.isEnabled else {
            await SafeToSpendNudgeScheduler.shared.clearPendingNudges()
            return
        }
        guard activeUserId != nil else {
            await SafeToSpendNudgeScheduler.shared.clearPendingNudges()
            return
        }

        let snapshot = SafeToSpendSnapshot(
            safeToSpendToday: dashboardViewModel.budgetInsights?.safeToSpendToday ?? 0,
            currencyCode: activeProfile?.currency ?? "USD"
        )
        await SafeToSpendNudgeScheduler.shared.syncNudge(
            snapshot: snapshot,
            preferences: safeToSpendNudgePreferences.snapshot
        )
        #endif
    }

    // MARK: - Weekly insight digest

    private func refreshWeeklyDigestAuthorization() async {
        #if canImport(SpendWiseNativeCore)
        let status = await WeeklyInsightDigestScheduler.shared.authorizationStatus()
        await MainActor.run {
            let message = status == .denied
                ? "Turn notifications back on in iPhone Settings to receive your weekly digest."
                : "A short written recap of your week arrives once a week."
            weeklyDigestPreferences.updateAuthorizationStatus(status, message: message)
        }
        #endif
    }

    private func handleWeeklyDigestPreferenceChange() async {
        #if canImport(SpendWiseNativeCore)
        let status: BudgetAlertAuthorizationStatus
        if weeklyDigestPreferences.isEnabled {
            status = await WeeklyInsightDigestScheduler.shared.requestAuthorizationIfNeeded()
        } else {
            status = await WeeklyInsightDigestScheduler.shared.authorizationStatus()
        }

        await MainActor.run {
            let message = status == .denied
                ? "The weekly digest is off in iPhone Settings. Turn notifications on there to use it."
                : "You'll get a short written recap of your week, once a week."
            weeklyDigestPreferences.updateAuthorizationStatus(status, message: message)
            if weeklyDigestPreferences.isEnabled && !status.isAuthorized {
                weeklyDigestPreferences.isEnabled = false
            }
        }

        if !weeklyDigestPreferences.isEnabled {
            if status == .denied {
                toastManager.show("Turn on notifications in iPhone Settings to use the weekly digest.", style: .error)
            }
            await WeeklyInsightDigestScheduler.shared.clearPendingDigests()
            return
        }

        if status.isAuthorized {
            toastManager.show("Weekly digest enabled", style: .success)
            await syncWeeklyDigest()
        }
        #endif
    }

    private func syncWeeklyDigest() async {
        #if canImport(SpendWiseNativeCore)
        guard weeklyDigestPreferences.isEnabled else {
            await WeeklyInsightDigestScheduler.shared.clearPendingDigests()
            return
        }
        guard activeUserId != nil else {
            await WeeklyInsightDigestScheduler.shared.clearPendingDigests()
            return
        }

        let currencyCode = activeProfile?.currency ?? "USD"
        var lines = SpendWiseNoticedCalculator.notices(
            budgetInsights: dashboardViewModel.budgetInsights,
            monthOverMonthInsights: dashboardViewModel.monthOverMonthInsights,
            upcomingBills: dashboardViewModel.upcomingBills,
            avoidableSpendSummary: dashboardViewModel.avoidableSpendSummary,
            merchantInsights: dashboardViewModel.merchantInsights,
            monthlyRecap: dashboardViewModel.monthlyRecap,
            currencyCode: currencyCode,
            isCurrentMonth: true
        ).map(\.text)

        if let vm = splitViewModel {
            lines += SpendWiseNoticedCalculator.splitNotices(
                balances: vm.friendBalances,
                expenses: vm.expenses,
                settlements: vm.settlements,
                currentUid: activeUserId ?? "",
                currencyCode: currencyCode
            ).map(\.text)
        }

        await WeeklyInsightDigestScheduler.shared.syncDigest(
            noticeLines: lines,
            preferences: weeklyDigestPreferences.snapshot
        )
        #endif
    }

    private func handlePushNavigation(_ destination: String) {
        switch destination {
        case "add", "add-expense":
            // Widget "+" deep link → straight into the Smart Add composer.
            selectedTab = 0
            editingExpense = nil
            composerEntryType = .expense
            showEntryComposer = true
        case "home":
            selectedTab = 0
        case "ledger", "activity":
            selectedTab = 1
        case "plan":
            selectedTab = 2
        case "budget":
            planSegment = .budget
            selectedTab = 2
        case "goals":
            planSegment = .goals
            selectedTab = 2
        case "bills":
            planSegment = .bills
            selectedTab = 2
        case "settings":
            selectedTab = 3
        case "split", "split-tab":
            selectedTab = 4
        case let dest where dest.hasPrefix("group:"):
            // "Rahul added ₹450 in Goa" lands INSIDE Goa.
            pendingSplitGroupId = String(dest.dropFirst("group:".count))
            selectedTab = 4
        case "add_expense":
            selectedTab = 1
            editingExpense = nil
            composerEntryType = .expense
            showEntryComposer = true
        default:
            break
        }
    }
}

private actor NativePrototypeDataStore {
    private(set) var currentUserId: String?
    private var profilesByUserId: [String: UserProfile] = [:]
    private var expensesByUserMonth: [String: [Expense]] = [:]
    private var recurringRulesByUser: [String: [RecurringRule]] = [:]
    private var skippedOccurrenceKeysByUser: [String: Set<String>] = [:]
    private var budgetsByUserMonth: [String: BudgetData] = [:]
    private var activeGoalsCountByUser: [String: Int] = [:]
    private let calendar = Calendar.current

    init() {}

    func sessionUserId() -> String? {
        currentUserId
    }

    func setSessionUserId(_ userId: String?) {
        currentUserId = userId
    }

    func profile(userId: String) -> UserProfile? {
        profilesByUserId[userId]
    }

    func upsertProfile(_ profile: UserProfile) {
        profilesByUserId[profile.id] = profile
    }

    func deleteUserData(userId: String) {
        profilesByUserId.removeValue(forKey: userId)
        recurringRulesByUser.removeValue(forKey: userId)
        skippedOccurrenceKeysByUser.removeValue(forKey: userId)
        activeGoalsCountByUser.removeValue(forKey: userId)

        for key in expensesByUserMonth.keys where key.hasPrefix("\(userId)::") {
            expensesByUserMonth.removeValue(forKey: key)
        }
        for key in budgetsByUserMonth.keys where key.hasPrefix("\(userId)::") {
            budgetsByUserMonth.removeValue(forKey: key)
        }

        if currentUserId == userId {
            currentUserId = nil
        }
    }

    func ensureSeedData(userId: String, displayName: String = "SpendWise User", email: String = "user@spendwise.app", currency: String = "USD") {
        if profilesByUserId[userId] == nil {
            profilesByUserId[userId] = UserProfile(
                id: userId,
                displayName: displayName,
                email: email,
                currency: currency
            )
        }

        let currentMonth = MonthKeyFormatter.monthKey(for: Date(), calendar: calendar)
        let monthStoreKey = monthlyStoreKey(userId: userId, month: currentMonth)

        if expensesByUserMonth[monthStoreKey] == nil {
            let now = Date()
            expensesByUserMonth[monthStoreKey] = [
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Chipotle",
                    category: "food",
                    amount: Decimal(string: "14.25")!,
                    currency: "USD",
                    date: now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Uber to campus",
                    category: "transport",
                    amount: Decimal(string: "12.80")!,
                    currency: "USD",
                    date: now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Trader Joe's groceries",
                    category: "food",
                    amount: Decimal(string: "67.42")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -1, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Amazon - headphones",
                    category: "shopping",
                    amount: Decimal(string: "49.99")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -1, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "CVS Pharmacy",
                    category: "health",
                    amount: Decimal(string: "23.15")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -2, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Movie tickets",
                    category: "entertainment",
                    amount: Decimal(string: "28.00")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -3, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Coursera subscription",
                    category: "education",
                    amount: Decimal(string: "39.00")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -4, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Waymo ride",
                    category: "transport",
                    amount: Decimal(string: "15.30")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -5, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "DoorDash dinner",
                    category: "food",
                    amount: Decimal(string: "24.10")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -5, to: now) ?? now,
                    month: currentMonth,
                    type: .expense
                ),
                Expense(
                    id: UUID().uuidString,
                    userId: userId,
                    note: "Paycheck",
                    category: "salary",
                    amount: Decimal(string: "2100.00")!,
                    currency: "USD",
                    date: calendar.date(byAdding: .day, value: -6, to: now) ?? now,
                    month: currentMonth,
                    type: .income
                ),
            ]
        }

        if recurringRulesByUser[userId] == nil {
            let firstOfMonth = MonthKeyNavigator.date(from: currentMonth, calendar: calendar) ?? Date()
            recurringRulesByUser[userId] = [
                RecurringRule(
                    id: "rent-\(userId)",
                    userId: userId,
                    note: "Rent",
                    amount: Decimal(string: "950.00")!,
                    category: "rent",
                    currency: "USD",
                    frequency: .monthly,
                    startDate: firstOfMonth,
                    isActive: true
                ),
                RecurringRule(
                    id: "gym-\(userId)",
                    userId: userId,
                    note: "Gym membership",
                    amount: Decimal(string: "29.99")!,
                    category: "health",
                    currency: "USD",
                    frequency: .monthly,
                    startDate: calendar.date(byAdding: .day, value: -14, to: Date()) ?? Date(),
                    isActive: true
                ),
                RecurringRule(
                    id: "netflix-\(userId)",
                    userId: userId,
                    note: "Netflix",
                    amount: Decimal(string: "15.49")!,
                    category: "entertainment",
                    currency: "USD",
                    frequency: .monthly,
                    startDate: firstOfMonth,
                    isActive: true
                ),
                RecurringRule(
                    id: "spotify-\(userId)",
                    userId: userId,
                    note: "Spotify Premium",
                    amount: Decimal(string: "10.99")!,
                    category: "subscription",
                    currency: "USD",
                    frequency: .monthly,
                    startDate: firstOfMonth,
                    isActive: true
                ),
            ]
        }

        if budgetsByUserMonth[monthStoreKey] == nil {
            budgetsByUserMonth[monthStoreKey] = BudgetData(
                overall: Decimal(string: "2500.00")!,
                categories: [
                    "food": Decimal(string: "600.00")!,
                    "transport": Decimal(string: "300.00")!,
                    "rent": Decimal(string: "950.00")!,
                    "entertainment": Decimal(string: "200.00")!,
                    "shopping": Decimal(string: "250.00")!,
                    "health": Decimal(string: "100.00")!,
                    "education": Decimal(string: "100.00")!,
                ],
                currency: "USD"
            )
        }
        if activeGoalsCountByUser[userId] == nil {
            activeGoalsCountByUser[userId] = 2
        }
        if skippedOccurrenceKeysByUser[userId] == nil {
            skippedOccurrenceKeysByUser[userId] = []
        }
    }

    func monthlyExpenses(userId: String, month: String) -> [Expense] {
        expensesByUserMonth[monthlyStoreKey(userId: userId, month: month), default: []]
    }

    func addExpense(_ expense: Expense) {
        let normalizedMonth = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date, calendar: calendar)
        let key = monthlyStoreKey(userId: expense.userId, month: normalizedMonth)
        var current = expensesByUserMonth[key, default: []]
        current.append(expense)
        expensesByUserMonth[key] = current
    }

    func updateExpense(_ expense: Expense) {
        removeExpense(expenseId: expense.id)
        addExpense(expense)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) {
        let key = monthlyStoreKey(userId: userId, month: month)
        var monthExpenses = expensesByUserMonth[key, default: []]
        monthExpenses.removeAll { $0.id == expenseId }
        expensesByUserMonth[key] = monthExpenses
    }

    func removeExpense(expenseId: String) {
        for key in expensesByUserMonth.keys {
            var values = expensesByUserMonth[key, default: []]
            let originalCount = values.count
            values.removeAll { $0.id == expenseId }
            if values.count != originalCount {
                expensesByUserMonth[key] = values
            }
        }
    }

    func recurringRules(userId: String) -> [RecurringRule] {
        recurringRulesByUser[userId, default: []]
    }

    func addRecurringRule(userId: String, rule: RecurringRule) {
        var rules = recurringRulesByUser[userId, default: []]
        rules.insert(rule, at: 0)
        recurringRulesByUser[userId] = rules
    }

    func updateRecurringRule(userId: String, rule: RecurringRule) {
        var rules = recurringRulesByUser[userId, default: []]
        if let idx = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[idx] = rule
        }
        recurringRulesByUser[userId] = rules
    }

    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) {
        var rules = recurringRulesByUser[userId, default: []]
        if let idx = rules.firstIndex(where: { $0.id == ruleId }) {
            var rule = rules[idx]
            rule = RecurringRule(
                id: rule.id,
                userId: rule.userId,
                note: rule.note,
                amount: rule.amount,
                category: rule.category,
                categoryId: rule.categoryId,
                currency: rule.currency,
                frequency: rule.frequency,
                startDate: rule.startDate,
                isActive: isActive,
                createdAt: rule.createdAt
            )
            rules[idx] = rule
        }
        recurringRulesByUser[userId] = rules
    }

    func deleteRecurringRule(userId: String, ruleId: String) {
        var rules = recurringRulesByUser[userId, default: []]
        rules.removeAll { $0.id == ruleId }
        recurringRulesByUser[userId] = rules

        for key in expensesByUserMonth.keys where key.hasPrefix("\(userId)::") {
            var values = expensesByUserMonth[key, default: []]
            values.removeAll { $0.recurringId == ruleId }
            expensesByUserMonth[key] = values
        }
    }

    func skippedOccurrenceKeys(userId: String) -> Set<String> {
        skippedOccurrenceKeysByUser[userId, default: []]
    }

    func addSkippedOccurrenceKey(userId: String, occurrenceKey: String) {
        var keys = skippedOccurrenceKeysByUser[userId, default: []]
        keys.insert(occurrenceKey)
        skippedOccurrenceKeysByUser[userId] = keys
    }

    func removeSkippedOccurrenceKey(userId: String, occurrenceKey: String) {
        var keys = skippedOccurrenceKeysByUser[userId, default: []]
        keys.remove(occurrenceKey)
        skippedOccurrenceKeysByUser[userId] = keys
    }

    func budget(userId: String, month: String) -> BudgetData? {
        budgetsByUserMonth[monthlyStoreKey(userId: userId, month: month)]
    }

    func setBudget(userId: String, month: String, budget: BudgetData) {
        budgetsByUserMonth[monthlyStoreKey(userId: userId, month: month)] = budget
    }

    func removeBudget(userId: String, month: String) {
        budgetsByUserMonth.removeValue(forKey: monthlyStoreKey(userId: userId, month: month))
    }

    func activeGoalsCount(userId: String) -> Int {
        activeGoalsCountByUser[userId, default: 0]
    }

    func hasRecurringOccurrence(userId: String, month: String, occurrenceKey: String) -> Bool {
        let key = monthlyStoreKey(userId: userId, month: month)
        return expensesByUserMonth[key, default: []].contains { $0.recurringOccurrenceKey == occurrenceKey }
    }

    func removeRecurringOccurrence(userId: String, month: String, occurrenceKey: String) -> Bool {
        let key = monthlyStoreKey(userId: userId, month: month)
        var values = expensesByUserMonth[key, default: []]
        let originalCount = values.count
        values.removeAll { $0.recurringOccurrenceKey == occurrenceKey }
        expensesByUserMonth[key] = values
        return values.count != originalCount
    }

    private func monthlyStoreKey(userId: String, month: String) -> String {
        "\(userId)::\(month)"
    }
}

private final class NativePrototypeAuthService: AuthActionService {
    private let store: NativePrototypeDataStore

    init(store: NativePrototypeDataStore) {
        self.store = store
    }

    func currentUserId() async throws -> String? {
        await store.sessionUserId()
    }

    func loadProfile(userId: String) async throws -> UserProfile {
        if let profile = await store.profile(userId: userId) {
            return profile
        }
        throw NSError(domain: "NativePrototypeAuthService", code: 404, userInfo: [
            NSLocalizedDescriptionKey: "SpendWise could not find this profile. Sign in again to continue."
        ])
    }

    func updateProfile(
        userId: String,
        displayName: String,
        email: String,
        currentPassword: String?
    ) async throws -> ProfileUpdateResult {
        let cleanDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanDisplayName.isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Display name is required."
            ])
        }

        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanEmail.contains("@"), cleanEmail.contains(".") else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Enter a valid email address."
            ])
        }

        if var profile = await store.profile(userId: userId) {
            let existingEmail = profile.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if cleanEmail != existingEmail {
                let password = currentPassword?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !password.isEmpty else {
                    throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                        NSLocalizedDescriptionKey: "Enter your current password to change your email."
                    ])
                }
            }

            profile.displayName = cleanDisplayName
            profile.email = cleanEmail
            await store.upsertProfile(profile)
            return ProfileUpdateResult(profile: profile)
        }

        throw NSError(domain: "NativePrototypeAuthService", code: 404, userInfo: [
            NSLocalizedDescriptionKey: "SpendWise could not find this profile. Sign in again to continue."
        ])
    }

    func updateCurrency(userId: String, currency: String) async throws {
        if var profile = await store.profile(userId: userId) {
            profile.currency = currency
            await store.upsertProfile(profile)
        }
    }

    func updatePassword(currentPassword: String, newPassword: String) async throws {
        guard !currentPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Current password is required."
            ])
        }
        guard newPassword.count >= 6 else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "New password must be at least 6 characters."
            ])
        }
    }

    func deleteAccount(userId: String, currentPassword: String) async throws {
        guard !currentPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Current password is required."
            ])
        }
        await store.deleteUserData(userId: userId)
    }

    func signOut() async throws {
        await store.setSessionUserId(nil)
    }

    func signIn(email: String, password: String) async throws -> String {
        guard !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Email is required."
            ])
        }
        guard !password.isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Password is required."
            ])
        }

        let userId = "demo-user"
        await store.ensureSeedData(
            userId: userId,
            displayName: "Daksh",
            email: email.lowercased(),
            currency: "USD"
        )
        await store.setSessionUserId(userId)
        return userId
    }

    func signUp(
        email: String,
        password: String,
        displayName: String,
        currency: String
    ) async throws -> String {
        guard !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Email is required."
            ])
        }
        guard password.count >= 6 else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Password must be at least 6 characters."
            ])
        }
        let cleanDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let userId = cleanDisplayName.isEmpty ? "demo-user" : "user-\(abs(cleanDisplayName.hashValue))"
        await store.ensureSeedData(
            userId: userId,
            displayName: cleanDisplayName.isEmpty ? "SpendWise User" : cleanDisplayName,
            email: email.lowercased(),
            currency: currency
        )
        await store.setSessionUserId(userId)
        return userId
    }

    func sendPasswordReset(email: String) async throws {
        guard !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(domain: "NativePrototypeAuthService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Email is required."
            ])
        }
    }
}

private final class NativePrototypeExpensesService: ExpensesService {
    private let store: NativePrototypeDataStore
    private let calendar = Calendar.current

    init(store: NativePrototypeDataStore) {
        self.store = store
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        await store.ensureSeedData(userId: userId)
        return await store.monthlyExpenses(userId: userId, month: month)
    }

    func addExpense(_ expense: Expense) async throws {
        var normalized = expense
        let normalizedDate = calendar.startOfDay(for: expense.date)
        normalized.date = normalizedDate
        normalized.month = expense.month ?? MonthKeyFormatter.monthKey(for: normalizedDate, calendar: calendar)
        await store.addExpense(normalized)
    }

    func updateExpense(_ expense: Expense) async throws {
        var normalized = expense
        let normalizedDate = calendar.startOfDay(for: expense.date)
        normalized.date = normalizedDate
        normalized.month = expense.month ?? MonthKeyFormatter.monthKey(for: normalizedDate, calendar: calendar)
        await store.updateExpense(normalized)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        await store.deleteExpense(userId: userId, expenseId: expenseId, month: month)
    }
}

private final class NativePrototypeRecurringService: RecurringService, RecurringSkipService {
    private let store: NativePrototypeDataStore
    private let calendar = Calendar.current
    private let calculator = UpcomingBillsCalculator(calendar: .current)

    init(store: NativePrototypeDataStore) {
        self.store = store
    }

    func recurringRules(userId: String) async throws -> [RecurringRule] {
        await store.ensureSeedData(userId: userId)
        return await store.recurringRules(userId: userId)
    }

    func autoPost(userId: String, month: String) async throws {
        await store.ensureSeedData(userId: userId)
        let rules = await store.recurringRules(userId: userId)
        let skipped = await store.skippedOccurrenceKeys(userId: userId)

        guard let monthStart = MonthKeyNavigator.date(from: month, calendar: calendar),
              let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: monthStart),
              let monthEnd = calendar.date(byAdding: .day, value: -1, to: nextMonthStart),
              let span = calendar.dateComponents([.day], from: monthStart, to: monthEnd).day else {
            return
        }

        let upcoming = calculator.calculate(
            rules: rules,
            from: monthStart,
            daysAhead: max(span, 0),
            skippedOccurrenceKeys: skipped
        )

        for bill in upcoming {
            let billMonth = MonthKeyFormatter.monthKey(for: bill.dueDate, calendar: calendar)
            guard billMonth == month else { continue }
            let occurrenceKey = "\(bill.recurringRuleId):\(DayKeyFormatter.dayKey(for: bill.dueDate, calendar: calendar))"
            let exists = await store.hasRecurringOccurrence(userId: userId, month: month, occurrenceKey: occurrenceKey)
            if exists { continue }

            let expense = Expense(
                id: UUID().uuidString,
                userId: userId,
                note: bill.note,
                category: bill.category,
                amount: bill.amount,
                amountHome: bill.amount,
                exchangeRate: Decimal(string: "1.0"),
                currency: bill.currency,
                date: bill.dueDate,
                month: month,
                type: .expense,
                isRecurring: true,
                recurringId: bill.recurringRuleId,
                recurringOccurrenceKey: occurrenceKey
            )
            await store.addExpense(expense)
        }
    }

    func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal?) async throws {
        await store.ensureSeedData(userId: userId)
        let month = MonthKeyFormatter.monthKey(for: bill.dueDate, calendar: calendar)
        let occurrenceKey = "\(bill.recurringRuleId):\(DayKeyFormatter.dayKey(for: bill.dueDate, calendar: calendar))"

        let alreadyExists = await store.hasRecurringOccurrence(
            userId: userId,
            month: month,
            occurrenceKey: occurrenceKey
        )
        guard !alreadyExists else { return }

        let postedAmount = customAmount ?? bill.amount
        let expense = Expense(
            id: UUID().uuidString,
            userId: userId,
            note: bill.note,
            category: bill.category,
            amount: postedAmount,
            amountHome: postedAmount,
            exchangeRate: Decimal(string: "1.0"),
            currency: bill.currency,
            date: bill.dueDate,
            month: month,
            type: .expense,
            isRecurring: true,
            recurringId: bill.recurringRuleId,
            recurringOccurrenceKey: occurrenceKey
        )
        await store.addSkippedOccurrenceKey(userId: userId, occurrenceKey: occurrenceKey)
        await store.addExpense(expense)
    }

    func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws {
        await store.ensureSeedData(userId: userId)
        let month = MonthKeyFormatter.monthKey(for: dueDate, calendar: calendar)
        let occurrenceKey = "\(recurringRuleId):\(DayKeyFormatter.dayKey(for: dueDate, calendar: calendar))"
        await store.addSkippedOccurrenceKey(userId: userId, occurrenceKey: occurrenceKey)
        _ = await store.removeRecurringOccurrence(
            userId: userId,
            month: month,
            occurrenceKey: occurrenceKey
        )
    }

    func createRecurringRule(userId: String, rule: RecurringRule) async throws {
        await store.addRecurringRule(userId: userId, rule: rule)
    }

    func updateRecurringRule(userId: String, rule: RecurringRule) async throws {
        await store.updateRecurringRule(userId: userId, rule: rule)
    }

    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws {
        await store.setRecurringRuleActive(userId: userId, ruleId: ruleId, isActive: isActive)
    }

    func deleteRecurringRule(userId: String, ruleId: String) async throws {
        await store.deleteRecurringRule(userId: userId, ruleId: ruleId)
    }

    func skippedOccurrenceKeys(userId: String, from startDate: Date, daysAhead: Int) async throws -> Set<String> {
        _ = startDate
        _ = daysAhead
        return await store.skippedOccurrenceKeys(userId: userId)
    }
}

private final class NativePrototypeBudgetService: BudgetDataService {
    private let store: NativePrototypeDataStore

    init(store: NativePrototypeDataStore) {
        self.store = store
    }

    func monthlyBudget(userId: String, month: String) async throws -> Decimal? {
        await store.ensureSeedData(userId: userId)
        return await store.budget(userId: userId, month: month)?.overall
    }

    func loadBudget(userId: String, month: String) async throws -> BudgetData? {
        await store.ensureSeedData(userId: userId)
        return await store.budget(userId: userId, month: month)
    }

    func saveBudget(userId: String, month: String, budget: BudgetData) async throws {
        await store.setBudget(userId: userId, month: month, budget: budget)
    }

    func deleteBudget(userId: String, month: String) async throws {
        await store.removeBudget(userId: userId, month: month)
    }
}

private final class NativePrototypeGoalsService: GoalsDataService {
    private let store: NativePrototypeDataStore

    init(store: NativePrototypeDataStore) {
        self.store = store
    }

    func activeGoalsCount(userId: String) async throws -> Int {
        await store.ensureSeedData(userId: userId)
        return await store.activeGoalsCount(userId: userId)
    }

    func loadGoals(userId: String) async throws -> [SavingsGoal] {
        // Stub returns empty for prototype
        return []
    }

    func addGoal(_ goal: SavingsGoal) async throws {}
    func updateGoal(_ goal: SavingsGoal) async throws {}
    func deleteGoal(userId: String, goalId: String) async throws {}
    func addSavings(userId: String, goalId: String, amount: Decimal) async throws {}
}

// MARK: - Merchant Detail presentation target

/// Identifiable wrapper so `.sheet(item:)` can drive the merchant screen.
struct MerchantDetailTarget: Identifiable {
    let name: String
    var id: String { name }
}
