import UIKit
import Capacitor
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
        crashlytics.setCustomValue(email ?? "", forKey: "email")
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
    private var didConfigureRootWebView = false

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        FirebaseApp.configure()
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
        #endif
        window?.backgroundColor = .black
        DispatchQueue.main.async { [weak self] in
            self?.configureRootWebView()
            self?.presentNativePrototypeIfNeeded()
        }
        return true
    }

    #if canImport(UIKit)
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        #if canImport(FirebaseMessaging)
        Messaging.messaging().apnsToken = deviceToken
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
        // Re-apply tuning after lifecycle transitions (keyboard/orientation/background).
        configureRootWebView()
    }

    func applicationWillTerminate(_ application: UIApplication) {
        // Called when the application is about to terminate. Save data if appropriate. See also applicationDidEnterBackground:.
    }

    @available(iOS, introduced: 2.0, deprecated: 26.0)
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        // Called when the app was launched with a url. Feel free to add additional processing here,
        // but if you want the App API to support tracking app url opens, make sure to keep this call
        return ApplicationDelegateProxy.shared.application(app, open: url, options: options)
    }

    func application(_ application: UIApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        // Called when the app was launched with an activity, including Universal Links.
        // Feel free to add additional processing here, but if you want the App API to support
        // tracking app url opens, make sure to keep this call
        return ApplicationDelegateProxy.shared.application(application, continue: userActivity, restorationHandler: restorationHandler)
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

    private func configureRootWebView() {
        guard !didConfigureRootWebView else { return }

        guard
            let rootView = window?.rootViewController?.view,
            let webView = findWebView(in: rootView)
        else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.configureRootWebView()
            }
            return
        }

        didConfigureRootWebView = true

        webView.backgroundColor = .black
        webView.isOpaque = false

        let scrollView = webView.scrollView
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.bounces = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.contentInset = .zero
        scrollView.scrollIndicatorInsets = .zero
    }

    private func findWebView(in view: UIView) -> WKWebView? {
        if let webView = view as? WKWebView {
            return webView
        }
        for subview in view.subviews {
            if let webView = findWebView(in: subview) {
                return webView
            }
        }
        return nil
    }

    private func presentNativePrototypeIfNeeded() {
        #if canImport(SpendWiseNativeCore)
        guard NativePrototypeLaunchOptions.shouldPresent else { return }
        guard #available(iOS 17.0, *) else { return }
        guard let rootViewController = window?.rootViewController else { return }
        guard rootViewController.presentedViewController == nil else { return }

        let host = UIHostingController(rootView: SpendWiseNativePrototypeHostView())
        host.modalPresentationStyle = .fullScreen
        rootViewController.present(host, animated: false)
        #endif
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
        guard let destination = userInfo["destination"] as? String, !destination.isEmpty else {
            return
        }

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

private enum SpendWiseTabItem: String, CaseIterable {
    case dashboard = "/dashboard"
    case expenses = "/expenses"
    case budgets = "/budgets"
    case settings = "/settings"

    var title: String {
        switch self {
        case .dashboard: return "Home"
        case .expenses: return "Expenses"
        case .budgets: return "Budgets"
        case .settings: return "Settings"
        }
    }

    var symbolName: String {
        switch self {
        case .dashboard: return "house.fill"
        case .expenses: return "creditcard.fill"
        case .budgets: return "chart.pie.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

class SpendWiseBridgeViewController: CAPBridgeViewController, WKScriptMessageHandler, UIDocumentPickerDelegate {
    private let routeHandlerName = "spendwiseRoute"
    private let modalHandlerName = "spendwiseModal"
    private let toastHandlerName = "spendwiseToast"
    private let confirmHandlerName = "spendwiseConfirm"
    private let csvImportHandlerName = "spendwiseCSVImport"
    private let demoModeHandlerName = "spendwiseDemoMode"
    private let biometricHandlerName = "spendwiseBiometric"
    private let confirmResponseEventName = "spendwise-native-confirm-response"
    private let csvImportResponseEventName = "spendwise-native-csv-import-response"
    private let demoModeResponseEventName = "spendwise-native-demo-mode-response"
    private let biometricResponseEventName = "spendwise-native-biometric-response"
    private let biometricEnabledDefaultsKey = "spendwise.biometric.enabled"
    private let demoModeEnabledDefaultsKey = "spendwise.demo.enabled"
    // Keep iOS visual navigation aligned with the web design system.
    // Set to true only when intentionally using the custom native tab chrome.
    private let useNativeTabBar = false
    private var attachedMessageHandlers = false
    private weak var routeUserContentController: WKUserContentController?

    private var tabContainerView: UIView?
    private var tabButtons: [SpendWiseTabItem: UIButton] = [:]
    private var selectedTab: SpendWiseTabItem = .dashboard
    private var isTabBarHiddenForKeyboard = false
    private var isTabBarHiddenForModal = false
    private var isTabBarHiddenForRoute = false
    private var isTabBarCurrentlyHidden = false
    private var biometricLockOverlay: UIVisualEffectView?
    private var biometricUnlockButton: UIButton?
    private var isBiometricPromptInFlight = false
    private var isBiometricLocked = false
    private var pendingCSVImportRequestId: String?
    private var activeToastView: NativeToastBannerView?
    private var pendingToastPayloads: [NativeToastPayload] = []
    private var lastInjectedInsets = UIEdgeInsets(top: -1, left: 0, bottom: 0, right: 0)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureRootWebView()
        if useNativeTabBar {
            setupNativeTabBar()
            setupNativeTabSwipeGestures()
        }
        setupBiometricLockOverlay()
        observeKeyboardVisibility()
        observeAppLifecycle()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        attachMessageHandlersIfNeeded()
        injectSafeAreaInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        injectSafeAreaInsets()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        injectSafeAreaInsets()
    }

    deinit {
        if attachedMessageHandlers {
            routeUserContentController?.removeScriptMessageHandler(forName: routeHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: modalHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: toastHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: confirmHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: csvImportHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: demoModeHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: biometricHandlerName)
        }
        NotificationCenter.default.removeObserver(self)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case routeHandlerName:
            handleRouteMessage(message.body)
        case modalHandlerName:
            handleModalMessage(message.body)
        case toastHandlerName:
            handleToastMessage(message.body)
        case confirmHandlerName:
            handleConfirmMessage(message.body)
        case csvImportHandlerName:
            handleCSVImportMessage(message.body)
        case demoModeHandlerName:
            handleDemoModeMessage(message.body)
        case biometricHandlerName:
            handleBiometricMessage(message.body)
        default:
            break
        }
    }

    private func configureRootWebView() {
        guard let webView = bridge?.webView else { return }
        webView.backgroundColor = .black
        webView.isOpaque = false

        let scrollView = webView.scrollView
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.bounces = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.contentInset = .zero
        scrollView.scrollIndicatorInsets = .zero
    }

    private func injectSafeAreaInsets() {
        guard let webView = bridge?.webView else { return }
        let insets = view.safeAreaInsets
        guard insets != lastInjectedInsets else { return }
        lastInjectedInsets = insets
        let script = """
        (function() {
          var s = document.documentElement.style;
          s.setProperty('--native-safe-area-top', '\(insets.top)px');
          s.setProperty('--native-safe-area-bottom', '\(insets.bottom)px');
          s.setProperty('--native-safe-area-left', '\(insets.left)px');
          s.setProperty('--native-safe-area-right', '\(insets.right)px');
        })();
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func attachMessageHandlersIfNeeded() {
        guard !attachedMessageHandlers, let webView = bridge?.webView else { return }
        let userContentController = webView.configuration.userContentController
        if useNativeTabBar {
            userContentController.removeScriptMessageHandler(forName: routeHandlerName)
        }
        userContentController.removeScriptMessageHandler(forName: modalHandlerName)
        userContentController.removeScriptMessageHandler(forName: toastHandlerName)
        userContentController.removeScriptMessageHandler(forName: confirmHandlerName)
        userContentController.removeScriptMessageHandler(forName: csvImportHandlerName)
        userContentController.removeScriptMessageHandler(forName: demoModeHandlerName)
        userContentController.removeScriptMessageHandler(forName: biometricHandlerName)
        if useNativeTabBar {
            userContentController.add(self, name: routeHandlerName)
        }
        userContentController.add(self, name: modalHandlerName)
        userContentController.add(self, name: toastHandlerName)
        userContentController.add(self, name: confirmHandlerName)
        userContentController.add(self, name: csvImportHandlerName)
        userContentController.add(self, name: demoModeHandlerName)
        userContentController.add(self, name: biometricHandlerName)
        routeUserContentController = userContentController
        attachedMessageHandlers = true
    }

    private func setupNativeTabBar() {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = .clear
        container.layer.zPosition = 999
        view.addSubview(container)
        tabContainerView = container

        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            container.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            container.heightAnchor.constraint(equalToConstant: 84),
        ])

        let materialView = UIVisualEffectView(effect: makeLiquidTabEffect())
        materialView.translatesAutoresizingMaskIntoConstraints = false
        materialView.clipsToBounds = true
        materialView.layer.cornerRadius = 26
        materialView.layer.cornerCurve = .continuous
        materialView.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        materialView.layer.borderWidth = 1
        container.addSubview(materialView)

        NSLayoutConstraint.activate([
            materialView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            materialView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            materialView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            materialView.heightAnchor.constraint(equalToConstant: 64),
        ])

        let sheen = SheenOverlayView()
        sheen.translatesAutoresizingMaskIntoConstraints = false
        sheen.isUserInteractionEnabled = false
        materialView.contentView.addSubview(sheen)

        NSLayoutConstraint.activate([
            sheen.leadingAnchor.constraint(equalTo: materialView.contentView.leadingAnchor),
            sheen.trailingAnchor.constraint(equalTo: materialView.contentView.trailingAnchor),
            sheen.topAnchor.constraint(equalTo: materialView.contentView.topAnchor),
            sheen.bottomAnchor.constraint(equalTo: materialView.contentView.bottomAnchor),
        ])

        let leftStack = UIStackView()
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        leftStack.axis = .horizontal
        leftStack.spacing = 4
        leftStack.distribution = .fillEqually

        let rightStack = UIStackView()
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.axis = .horizontal
        rightStack.spacing = 4
        rightStack.distribution = .fillEqually

        materialView.contentView.addSubview(leftStack)
        materialView.contentView.addSubview(rightStack)

        NSLayoutConstraint.activate([
            leftStack.leadingAnchor.constraint(equalTo: materialView.contentView.leadingAnchor, constant: 8),
            leftStack.centerYAnchor.constraint(equalTo: materialView.contentView.centerYAnchor),
            leftStack.trailingAnchor.constraint(equalTo: materialView.contentView.centerXAnchor, constant: -36),
            leftStack.heightAnchor.constraint(equalToConstant: 52),

            rightStack.leadingAnchor.constraint(equalTo: materialView.contentView.centerXAnchor, constant: 36),
            rightStack.centerYAnchor.constraint(equalTo: materialView.contentView.centerYAnchor),
            rightStack.trailingAnchor.constraint(equalTo: materialView.contentView.trailingAnchor, constant: -8),
            rightStack.heightAnchor.constraint(equalToConstant: 52),

            leftStack.widthAnchor.constraint(equalTo: rightStack.widthAnchor),
        ])

        let tabOrder: [SpendWiseTabItem] = [.dashboard, .expenses, .budgets, .settings]
        for (index, item) in tabOrder.enumerated() {
            let button = makeTabButton(for: item)
            tabButtons[item] = button
            if index < 2 {
                leftStack.addArrangedSubview(button)
            } else {
                rightStack.addArrangedSubview(button)
            }
        }

        let addButton = UIButton(type: .system)
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.setImage(UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 27, weight: .bold)), for: .normal)
        addButton.tintColor = .white
        addButton.backgroundColor = UIColor.systemBlue
        addButton.layer.cornerRadius = 28
        addButton.layer.cornerCurve = .continuous
        addButton.layer.borderWidth = 1
        addButton.layer.borderColor = UIColor.white.withAlphaComponent(0.38).cgColor
        addButton.layer.shadowColor = UIColor.systemBlue.cgColor
        addButton.layer.shadowOpacity = 0.45
        addButton.layer.shadowRadius = 12
        addButton.layer.shadowOffset = CGSize(width: 0, height: 8)
        addButton.addAction(UIAction { [weak self] _ in
            self?.sendAddExpenseEventToWeb()
        }, for: .touchUpInside)
        container.addSubview(addButton)

        NSLayoutConstraint.activate([
            addButton.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            addButton.centerYAnchor.constraint(equalTo: materialView.topAnchor),
            addButton.heightAnchor.constraint(equalToConstant: 56),
            addButton.widthAnchor.constraint(equalTo: addButton.heightAnchor),
        ])

        updateSelectedTab(.dashboard)
    }

    private func setupNativeTabSwipeGestures() {
        // Tab swipe gestures removed — standard iOS tab app behavior only.
    }

    private func makeTabButton(for item: SpendWiseTabItem) -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.layer.cornerRadius = 14
        button.layer.cornerCurve = .continuous
        button.clipsToBounds = true

        var config = UIButton.Configuration.plain()
        config.title = item.title
        config.image = UIImage(systemName: item.symbolName)
        config.imagePlacement = .top
        config.imagePadding = 2
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        config.baseForegroundColor = UIColor.white.withAlphaComponent(0.72)
        config.attributedTitle = AttributedString(item.title, attributes: AttributeContainer([
            .font: UIFont.systemFont(ofSize: 11, weight: .semibold)
        ]))
        button.configuration = config

        button.addAction(UIAction { [weak self] _ in
            self?.handleNativeTabTap(item)
        }, for: .touchUpInside)
        return button
    }

    private func makeLiquidTabEffect() -> UIVisualEffect {
        if let dynamicGlass = makeDynamicGlassEffect() {
            return dynamicGlass
        }

        if #available(iOS 15.0, *) {
            return UIBlurEffect(style: .systemUltraThinMaterialDark)
        }
        return UIBlurEffect(style: .dark)
    }

    private func makeDynamicGlassEffect() -> UIVisualEffect? {
        guard let glassClass = NSClassFromString("UIGlassEffect") else { return nil }
        let selectors = [
            NSSelectorFromString("effect"),
            NSSelectorFromString("defaultEffect"),
            NSSelectorFromString("regularEffect"),
        ]

        for selector in selectors {
            guard let method = class_getClassMethod(glassClass, selector) else { continue }
            typealias EffectFactory = @convention(c) (AnyClass, Selector) -> AnyObject?
            let imp = method_getImplementation(method)
            let factory = unsafeBitCast(imp, to: EffectFactory.self)
            if let effect = factory(glassClass, selector) as? UIVisualEffect {
                return effect
            }
        }
        return nil
    }

    private func handleNativeTabTap(_ item: SpendWiseTabItem) {
        updateSelectedTab(item)
        sendNavigationEventToWeb(path: item.rawValue)
    }

    @objc private func handleNativeTabSwipe(_ gesture: UISwipeGestureRecognizer) {
        // No-op — tab swipe removed for standard iOS tab app behavior.
    }

    private func handleRouteMessage(_ body: Any) {
        guard useNativeTabBar else { return }
        var path: String?
        var isVisible: Bool?

        if let rawPath = body as? String {
            path = rawPath
        } else if let payload = body as? [String: Any] {
            path = payload["path"] as? String
            isVisible = payload["visible"] as? Bool
        }

        if let routePath = path {
            if let tab = tabItem(forPath: routePath) {
                updateSelectedTab(tab)
                if isVisible == nil {
                    isVisible = true
                }
            } else if isVisible == nil {
                isVisible = false
            }
        }

        guard let shouldShowTabBar = isVisible else { return }
        isTabBarHiddenForRoute = !shouldShowTabBar
        updateTabBarVisibility(animated: true)
    }

    private func handleModalMessage(_ body: Any) {
        guard let isOpen = body as? Bool else { return }
        isTabBarHiddenForModal = isOpen
        updateTabBarVisibility(animated: true)
    }

    private func handleToastMessage(_ body: Any) {
        if let rawMessage = body as? String {
            enqueueToast(NativeToastPayload(message: rawMessage, type: .info, duration: 2.2))
            return
        }

        guard let payload = body as? [String: Any] else { return }
        let message = (payload["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !message.isEmpty else { return }
        let type = NativeToastType(rawValue: (payload["type"] as? String ?? "info").lowercased()) ?? .info
        let durationSeconds = max(1.2, min(6.0, (payload["duration"] as? NSNumber)?.doubleValue ?? 2.2))
        enqueueToast(NativeToastPayload(message: message, type: type, duration: durationSeconds))
    }

    private func enqueueToast(_ payload: NativeToastPayload) {
        pendingToastPayloads.append(payload)
        presentNextToastIfNeeded()
    }

    private func presentNextToastIfNeeded() {
        guard activeToastView == nil, !pendingToastPayloads.isEmpty else { return }
        let payload = pendingToastPayloads.removeFirst()

        let toast = NativeToastBannerView(payload: payload)
        toast.translatesAutoresizingMaskIntoConstraints = false
        toast.alpha = 0
        toast.transform = CGAffineTransform(translationX: 0, y: -24)
        view.addSubview(toast)
        activeToastView = toast

        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            toast.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -24),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 12),
        ])

        UIView.animate(withDuration: 0.23, delay: 0, options: [.curveEaseOut], animations: {
            toast.alpha = 1
            toast.transform = .identity
        })

        DispatchQueue.main.asyncAfter(deadline: .now() + payload.duration) { [weak self, weak toast] in
            guard let self, let toast, self.activeToastView === toast else { return }
            self.dismissActiveToast()
        }
    }

    private func dismissActiveToast() {
        guard let toast = activeToastView else { return }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseIn], animations: {
            toast.alpha = 0
            toast.transform = CGAffineTransform(translationX: 0, y: -18)
        }, completion: { [weak self] _ in
            toast.removeFromSuperview()
            guard let self else { return }
            self.activeToastView = nil
            self.presentNextToastIfNeeded()
        })
    }

    private func handleConfirmMessage(_ body: Any) {
        guard let payload = body as? [String: Any],
              let requestId = payload["requestId"] as? String
        else { return }

        let title = ((payload["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Confirm Action"
        let message = ((payload["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let confirmLabel = ((payload["confirmLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Confirm"
        let cancelLabel = ((payload["cancelLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Cancel"
        let isDanger = payload["danger"] as? Bool ?? true
        let delayMs = max(0, min(2500, (payload["delayMs"] as? NSNumber)?.doubleValue ?? 420))

        if presentedViewController != nil {
            sendConfirmResponse(requestId: requestId, confirmed: false, error: "Another modal is currently open.")
            return
        }

        let alert = UIAlertController(title: title, message: message, preferredStyle: .actionSheet)
        let confirmStyle: UIAlertAction.Style = isDanger ? .destructive : .default
        let confirmAction = UIAlertAction(title: confirmLabel, style: confirmStyle) { [weak self] _ in
            self?.sendConfirmResponse(requestId: requestId, confirmed: true)
        }
        confirmAction.isEnabled = false

        let cancelAction = UIAlertAction(title: cancelLabel, style: .cancel) { [weak self] _ in
            self?.sendConfirmResponse(requestId: requestId, confirmed: false)
        }

        alert.addAction(confirmAction)
        alert.addAction(cancelAction)

        if let popover = alert.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(
                x: view.bounds.midX,
                y: view.bounds.height - 84,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }

        present(alert, animated: true) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (delayMs / 1000.0)) {
                confirmAction.isEnabled = true
            }
        }
    }

    private func sendConfirmResponse(requestId: String, confirmed: Bool, error: String? = nil) {
        var payload: [String: Any] = [
            "requestId": requestId,
            "confirmed": confirmed,
            "success": true,
        ]
        if let error {
            payload["success"] = false
            payload["error"] = error
        }
        sendEventToWeb(eventName: confirmResponseEventName, detail: payload)
    }

    private func handleCSVImportMessage(_ body: Any) {
        guard let payload = body as? [String: Any],
              let requestId = payload["requestId"] as? String
        else { return }

        if pendingCSVImportRequestId != nil {
            sendCSVImportResponse(requestId: requestId, success: false, error: "A CSV import is already in progress.")
            return
        }

        pendingCSVImportRequestId = requestId
        let supportedTypes: [UTType] = [.commaSeparatedText, .tabSeparatedText, .plainText]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: supportedTypes, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        picker.modalPresentationStyle = .formSheet
        present(picker, animated: true, completion: nil)
    }

    private func handleDemoModeMessage(_ body: Any) {
        guard let payload = body as? [String: Any],
              let requestId = payload["requestId"] as? String
        else { return }

        let action = (payload["action"] as? String)?.lowercased() ?? "status"
        switch action {
        case "status":
            sendDemoModeResponse(requestId: requestId, success: true, enabled: isDemoModeEnabled(), data: demoPayload())
        case "setenabled":
            let enabled = payload["enabled"] as? Bool ?? false
            UserDefaults.standard.set(enabled, forKey: demoModeEnabledDefaultsKey)
            sendDemoModeResponse(requestId: requestId, success: true, enabled: enabled, data: demoPayload())
        case "sampledata":
            sendDemoModeResponse(requestId: requestId, success: true, enabled: isDemoModeEnabled(), data: demoPayload())
        default:
            sendDemoModeResponse(requestId: requestId, success: false, enabled: isDemoModeEnabled(), error: "Unsupported demo action: \(action)")
        }
    }

    private func isDemoModeEnabled() -> Bool {
        UserDefaults.standard.bool(forKey: demoModeEnabledDefaultsKey)
    }

    private func sendDemoModeResponse(
        requestId: String,
        success: Bool,
        enabled: Bool,
        data: [String: Any]? = nil,
        error: String? = nil
    ) {
        var payload: [String: Any] = [
            "requestId": requestId,
            "success": success,
            "enabled": enabled,
        ]
        if let data {
            payload["data"] = data
        }
        if let error {
            payload["error"] = error
        }
        sendEventToWeb(eventName: demoModeResponseEventName, detail: payload)
    }

    private func handleBiometricMessage(_ body: Any) {
        guard let payload = body as? [String: Any],
              let action = payload["action"] as? String,
              let requestId = payload["requestId"] as? String
        else { return }

        switch action {
        case "status":
            let availability = biometricAvailability()
            sendBiometricResponse(
                requestId: requestId,
                success: true,
                enabled: isBiometricLockEnabled(),
                available: availability.available,
                biometryType: availability.type
            )
        case "setEnabled":
            let enabled = payload["enabled"] as? Bool ?? false
            UserDefaults.standard.set(enabled, forKey: biometricEnabledDefaultsKey)
            if !enabled {
                isBiometricLocked = false
                hideBiometricLockOverlay()
            }
            let availability = biometricAvailability()
            sendBiometricResponse(
                requestId: requestId,
                success: true,
                enabled: enabled,
                available: availability.available,
                biometryType: availability.type
            )
            if enabled {
                authenticateBiometric(reason: "Unlock SpendWise", requestId: nil)
            }
        case "authenticate":
            let reason = (payload["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            authenticateBiometric(reason: reason?.isEmpty == false ? reason! : "Unlock SpendWise", requestId: requestId)
        default:
            sendBiometricResponse(
                requestId: requestId,
                success: false,
                error: "Unsupported biometric action: \(action)"
            )
        }
    }

    private func updateSelectedTab(forPath path: String) {
        if let tab = tabItem(forPath: path) {
            updateSelectedTab(tab)
        }
    }

    private func tabItem(forPath path: String) -> SpendWiseTabItem? {
        if path.hasPrefix(SpendWiseTabItem.expenses.rawValue) { return .expenses }
        if path.hasPrefix(SpendWiseTabItem.budgets.rawValue) { return .budgets }
        if path.hasPrefix(SpendWiseTabItem.settings.rawValue) { return .settings }
        if path.hasPrefix(SpendWiseTabItem.dashboard.rawValue) { return .dashboard }
        return nil
    }

    private func updateSelectedTab(_ tab: SpendWiseTabItem) {
        selectedTab = tab
        for (item, button) in tabButtons {
            let isActive = (item == tab)
            button.backgroundColor = isActive ? UIColor.systemBlue.withAlphaComponent(0.22) : .clear
            button.layer.borderWidth = isActive ? 1 : 0
            button.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor

            var config = button.configuration
            config?.baseForegroundColor = isActive ? UIColor.systemBlue : UIColor.white.withAlphaComponent(0.72)
            button.configuration = config
        }
    }

    private func sendNavigationEventToWeb(path: String) {
        let payload: [String: String] = ["path": path]
        sendEventToWeb(eventName: "spendwise-native-navigate", detail: payload)
    }

    private func sendAddExpenseEventToWeb() {
        sendEventToWeb(eventName: "spendwise-native-add-expense", detail: nil)
    }

    private func sendEventToWeb(eventName: String, detail: [String: Any]?) {
        guard let webView = bridge?.webView else { return }

        let script: String
        if let detail = detail,
           let data = try? JSONSerialization.data(withJSONObject: detail, options: []),
           let json = String(data: data, encoding: .utf8) {
            script = "window.dispatchEvent(new CustomEvent('\(eventName)', { detail: \(json) }));"
        } else {
            script = "window.dispatchEvent(new Event('\(eventName)'));"
        }

        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func observeKeyboardVisibility() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillShow(_:)),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }

    private func observeAppLifecycle() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @objc private func handleAppWillResignActive() {
        guard isBiometricLockEnabled() else { return }
        isBiometricLocked = true
        showBiometricLockOverlay()
    }

    @objc private func handleAppDidBecomeActive() {
        guard isBiometricLockEnabled() else {
            isBiometricLocked = false
            hideBiometricLockOverlay()
            return
        }
        guard isBiometricLocked else { return }
        showBiometricLockOverlay()
        authenticateBiometric(reason: "Unlock SpendWise", requestId: nil)
    }

    private func isBiometricLockEnabled() -> Bool {
        return UserDefaults.standard.bool(forKey: biometricEnabledDefaultsKey)
    }

    private func biometricAvailability() -> (available: Bool, type: String) {
        let context = LAContext()
        var error: NSError?
        let available = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        let type: String
        switch context.biometryType {
        case .faceID:
            type = "faceId"
        case .touchID:
            type = "touchId"
        default:
            type = "none"
        }
        return (available, type)
    }

    private func setupBiometricLockOverlay() {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.alpha = 0
        blur.isHidden = true
        blur.isUserInteractionEnabled = true
        blur.layer.zPosition = 2000
        view.addSubview(blur)

        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            blur.topAnchor.constraint(equalTo: view.topAnchor),
            blur.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(stack)

        let icon = UIImageView(image: UIImage(systemName: "faceid"))
        icon.tintColor = UIColor.white.withAlphaComponent(0.95)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 42, weight: .medium)
        icon.setContentHuggingPriority(.required, for: .vertical)

        let title = UILabel()
        title.text = "Locked"
        title.textColor = .white
        title.font = UIFont.systemFont(ofSize: 26, weight: .bold)

        let subtitle = UILabel()
        subtitle.text = "Authenticate to continue"
        subtitle.textColor = UIColor.white.withAlphaComponent(0.7)
        subtitle.font = UIFont.systemFont(ofSize: 15, weight: .medium)

        let unlockButton = UIButton(type: .system)
        var unlockConfiguration = UIButton.Configuration.filled()
        unlockConfiguration.title = "Unlock"
        unlockConfiguration.baseForegroundColor = .white
        unlockConfiguration.baseBackgroundColor = UIColor.systemBlue.withAlphaComponent(0.95)
        unlockConfiguration.cornerStyle = .large
        unlockConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        unlockButton.configuration = unlockConfiguration
        unlockButton.addAction(UIAction { [weak self] _ in
            self?.authenticateBiometric(reason: "Unlock SpendWise", requestId: nil)
        }, for: .touchUpInside)

        biometricUnlockButton = unlockButton

        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(subtitle)
        stack.addArrangedSubview(unlockButton)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: blur.contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor),
        ])

        biometricLockOverlay = blur
    }

    private func showBiometricLockOverlay() {
        guard let overlay = biometricLockOverlay else { return }
        overlay.isHidden = false
        overlay.alpha = 1
        overlay.transform = .identity
        biometricUnlockButton?.isEnabled = !isBiometricPromptInFlight
    }

    private func hideBiometricLockOverlay() {
        guard let overlay = biometricLockOverlay else { return }
        UIView.animate(withDuration: 0.2, animations: {
            overlay.alpha = 0
        }, completion: { _ in
            overlay.isHidden = true
        })
    }

    private func authenticateBiometric(reason: String, requestId: String?) {
        guard !isBiometricPromptInFlight else { return }

        let context = LAContext()
        context.localizedCancelTitle = "Cancel"

        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            if let requestId {
                sendBiometricResponse(
                    requestId: requestId,
                    success: false,
                    error: authError?.localizedDescription ?? "Authentication is unavailable."
                )
            }
            return
        }

        isBiometricPromptInFlight = true
        biometricUnlockButton?.isEnabled = false

        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBiometricPromptInFlight = false
                self.biometricUnlockButton?.isEnabled = true

                if success {
                    self.isBiometricLocked = false
                    self.hideBiometricLockOverlay()
                } else if self.isBiometricLockEnabled() {
                    self.isBiometricLocked = true
                    self.showBiometricLockOverlay()
                }

                if let requestId {
                    self.sendBiometricResponse(
                        requestId: requestId,
                        success: success,
                        error: error?.localizedDescription
                    )
                }
            }
        }
    }

    private func sendBiometricResponse(
        requestId: String,
        success: Bool,
        enabled: Bool? = nil,
        available: Bool? = nil,
        biometryType: String? = nil,
        error: String? = nil
    ) {
        var payload: [String: Any] = [
            "requestId": requestId,
            "success": success,
        ]
        if let enabled {
            payload["enabled"] = enabled
        }
        if let available {
            payload["available"] = available
        }
        if let biometryType {
            payload["biometryType"] = biometryType
        }
        if let error {
            payload["error"] = error
        }
        sendEventToWeb(eventName: biometricResponseEventName, detail: payload)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        guard let requestId = pendingCSVImportRequestId else { return }
        pendingCSVImportRequestId = nil
        sendCSVImportResponse(requestId: requestId, success: false, error: "Import canceled.")
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let requestId = pendingCSVImportRequestId else { return }
        pendingCSVImportRequestId = nil

        guard let selectedURL = urls.first else {
            sendCSVImportResponse(requestId: requestId, success: false, error: "No file selected.")
            return
        }

        let canAccess = selectedURL.startAccessingSecurityScopedResource()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer {
                if canAccess {
                    selectedURL.stopAccessingSecurityScopedResource()
                }
            }
            guard let self else { return }

            do {
                let transactions = try self.parseCSVTransactions(from: selectedURL)
                DispatchQueue.main.async {
                    self.sendCSVImportResponse(
                        requestId: requestId,
                        success: true,
                        transactions: transactions
                    )
                }
            } catch {
                DispatchQueue.main.async {
                    self.sendCSVImportResponse(
                        requestId: requestId,
                        success: false,
                        error: error.localizedDescription
                    )
                }
            }
        }
    }

    private func sendCSVImportResponse(
        requestId: String,
        success: Bool,
        transactions: [[String: Any]]? = nil,
        error: String? = nil
    ) {
        var payload: [String: Any] = [
            "requestId": requestId,
            "success": success,
        ]
        if let transactions {
            payload["transactions"] = transactions
            payload["count"] = transactions.count
        }
        if let error {
            payload["error"] = error
        }
        sendEventToWeb(eventName: csvImportResponseEventName, detail: payload)
    }

    private func parseCSVTransactions(from url: URL) throws -> [[String: Any]] {
        let data = try Data(contentsOf: url)
        guard let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            throw NativeCSVImportError.unreadableFile
        }
        let lines = content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard lines.count > 1 else {
            throw NativeCSVImportError.emptyFile
        }

        let delimiter: Character = lines[0].contains("\t") ? "\t" : ","
        let headers = parseCSVLine(lines[0], delimiter: delimiter).map {
            $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let dateIndex = headers.firstIndex(where: {
            $0.contains("date") || $0.contains("posted")
        })
        let amountIndex = headers.firstIndex(where: {
            $0.contains("amount") || $0.contains("value")
        })
        let debitIndex = headers.firstIndex(where: {
            $0.contains("debit") || $0.contains("withdrawal")
        })
        let creditIndex = headers.firstIndex(where: {
            $0.contains("credit") || $0.contains("deposit")
        })
        let descriptionIndex = headers.firstIndex(where: {
            $0.contains("description") ||
            $0.contains("memo") ||
            $0.contains("narration") ||
            $0.contains("merchant")
        })

        guard let resolvedDateIndex = dateIndex else {
            throw NativeCSVImportError.missingDateColumn
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        let outputDateFormatter = DateFormatter()
        outputDateFormatter.locale = Locale(identifier: "en_US_POSIX")
        outputDateFormatter.dateFormat = "yyyy-MM-dd"

        var parsed: [[String: Any]] = []
        for line in lines.dropFirst() {
            let fields = parseCSVLine(line, delimiter: delimiter)
            guard fields.count > resolvedDateIndex else { continue }

            guard let date = parseCSVDate(fields[resolvedDateIndex], formatter: dateFormatter) else { continue }

            let rawAmount: Double
            if let resolvedAmountIndex = amountIndex, fields.count > resolvedAmountIndex {
                rawAmount = parseAmount(fields[resolvedAmountIndex])
            } else {
                let credit = creditIndex.flatMap { fields.count > $0 ? parseAmount(fields[$0]) : nil } ?? 0
                let debit = debitIndex.flatMap { fields.count > $0 ? parseAmount(fields[$0]) : nil } ?? 0
                rawAmount = credit != 0 ? credit : -abs(debit)
            }

            guard rawAmount != 0 else { continue }

            let description = descriptionIndex.flatMap {
                fields.count > $0 ? fields[$0].trimmingCharacters(in: .whitespacesAndNewlines) : nil
            } ?? ""

            let type = rawAmount < 0 ? "expense" : "income"
            let category = suggestCategory(description: description, signedAmount: rawAmount)
            let signedRounded = round(rawAmount * 100) / 100
            parsed.append([
                "date": outputDateFormatter.string(from: date),
                "amount": abs(signedRounded),
                "signedAmount": signedRounded,
                "type": type,
                "category": category,
                "note": description,
            ])
        }

        guard !parsed.isEmpty else {
            throw NativeCSVImportError.noTransactions
        }
        return parsed
    }

    private func parseCSVLine(_ line: String, delimiter: Character) -> [String] {
        var values: [String] = []
        var current = ""
        var insideQuotes = false

        for char in line {
            if char == "\"" {
                insideQuotes.toggle()
                continue
            }
            if char == delimiter && !insideQuotes {
                values.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                current = ""
            } else {
                current.append(char)
            }
        }
        values.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        return values
    }

    private func parseCSVDate(_ rawValue: String, formatter: DateFormatter) -> Date? {
        let sanitized = rawValue
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let patterns = [
            "yyyy-MM-dd", "MM/dd/yyyy", "dd/MM/yyyy", "MM-dd-yyyy",
            "dd-MM-yyyy", "yyyy/MM/dd", "MMM d, yyyy", "d MMM yyyy",
            "M/d/yyyy", "d/M/yyyy", "MM/dd/yy", "dd/MM/yy",
        ]

        for pattern in patterns {
            formatter.dateFormat = pattern
            if let parsed = formatter.date(from: sanitized) {
                return parsed
            }
        }
        return nil
    }

    private func parseAmount(_ rawValue: String) -> Double {
        let cleaned = rawValue
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "₹", with: "")
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "£", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(cleaned) ?? 0
    }

    private func suggestCategory(description: String, signedAmount: Double) -> String {
        let lower = description.lowercased()
        if signedAmount > 0 {
            if lower.contains("salary") || lower.contains("payroll") {
                return "salary"
            }
            if lower.contains("refund") || lower.contains("return") {
                return "refund"
            }
            if lower.contains("freelance") || lower.contains("invoice") {
                return "freelance"
            }
            return "other_income"
        }

        let mapping: [(String, [String])] = [
            ("food", ["food", "restaurant", "coffee", "grocery", "cafe", "ubereats"]),
            ("transport", ["uber", "lyft", "fuel", "gas", "taxi", "parking", "transit"]),
            ("shopping", ["amazon", "walmart", "target", "shop", "store"]),
            ("entertainment", ["spotify", "netflix", "hulu", "movie", "cinema", "game"]),
            ("bills", ["rent", "utility", "electric", "water", "internet", "insurance"]),
            ("health", ["pharmacy", "doctor", "hospital", "medical", "dental", "gym"]),
            ("education", ["school", "college", "course", "book", "tuition", "udemy"]),
        ]

        for (category, keywords) in mapping {
            if keywords.contains(where: { lower.contains($0) }) {
                return category
            }
        }
        return "other"
    }

    private func demoPayload() -> [String: Any] {
        let now = Date()
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        func day(_ offset: Int) -> String {
            let date = Calendar.current.date(byAdding: .day, value: offset, to: now) ?? now
            return dateFormatter.string(from: date)
        }

        return [
            "profile": [
                "displayName": "Demo User",
                "email": "demo@spendwise.app",
                "currency": "USD",
                "hasSeenOnboarding": true,
            ],
            "expenses": [
                ["date": day(-1), "amount": 18.75, "type": "expense", "category": "food", "note": "Coffee + breakfast"],
                ["date": day(-2), "amount": 44.20, "type": "expense", "category": "transport", "note": "Ride share"],
                ["date": day(-3), "amount": 128.00, "type": "expense", "category": "bills", "note": "Utility bill"],
                ["date": day(-4), "amount": 2400.00, "type": "income", "category": "salary", "note": "Monthly salary"],
            ],
            "recurring": [
                ["amount": 15.99, "category": "entertainment", "frequency": "monthly", "note": "Streaming"],
                ["amount": 120.0, "category": "bills", "frequency": "monthly", "note": "Electricity"],
            ],
            "budget": [
                "overall": 1800.0,
                "currency": "USD",
                "categories": [
                    "food": 350.0,
                    "transport": 220.0,
                    "shopping": 260.0,
                    "bills": 520.0,
                    "other": 180.0,
                ],
            ],
        ]
    }

    @objc private func handleKeyboardWillShow(_ notification: Notification) {
        isTabBarHiddenForKeyboard = true
        updateTabBarVisibility(animated: true, notification: notification)
    }

    @objc private func handleKeyboardWillHide(_ notification: Notification) {
        isTabBarHiddenForKeyboard = false
        updateTabBarVisibility(animated: true, notification: notification)
    }

    private func updateTabBarVisibility(animated: Bool, notification: Notification? = nil) {
        let shouldHide = isTabBarHiddenForKeyboard || isTabBarHiddenForModal || isTabBarHiddenForRoute
        guard shouldHide != isTabBarCurrentlyHidden else { return }
        isTabBarCurrentlyHidden = shouldHide

        if animated {
            animateNativeTabBar(hidden: shouldHide, notification: notification)
            return
        }

        guard let container = tabContainerView else { return }
        container.alpha = shouldHide ? 0 : 1
        container.transform = shouldHide ? CGAffineTransform(translationX: 0, y: 120) : .identity
    }

    private func animateNativeTabBar(hidden: Bool, notification: Notification?) {
        guard let container = tabContainerView else { return }

        let duration = (notification?.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        let curveRaw = (notification?.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue ?? 7
        let options = UIView.AnimationOptions(rawValue: curveRaw << 16)

        UIView.animate(
            withDuration: duration,
            delay: 0,
            options: [options, .beginFromCurrentState],
            animations: {
                container.alpha = hidden ? 0 : 1
                container.transform = hidden
                    ? CGAffineTransform(translationX: 0, y: 120)
                    : .identity
            },
            completion: nil
        )
    }
}

private final class SheenOverlayView: UIView {
    private let gradient = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        backgroundColor = .clear
        gradient.colors = [
            UIColor.white.withAlphaComponent(0.18).cgColor,
            UIColor.white.withAlphaComponent(0.04).cgColor,
            UIColor.clear.cgColor,
        ]
        gradient.locations = [0, 0.22, 0.58]
        gradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer.addSublayer(gradient)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
    }
}

private enum NativeToastType: String {
    case success
    case error
    case info

    var iconName: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .error: return "xmark.octagon.fill"
        case .info: return "info.circle.fill"
        }
    }

    var tintColor: UIColor {
        switch self {
        case .success: return UIColor.systemGreen
        case .error: return UIColor.systemRed
        case .info: return UIColor.systemBlue
        }
    }
}

private struct NativeToastPayload {
    let message: String
    let type: NativeToastType
    let duration: TimeInterval
}

private final class NativeToastBannerView: UIView {
    init(payload: NativeToastPayload) {
        super.init(frame: .zero)
        layer.shadowColor = payload.type.tintColor.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 6)

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 16
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        blur.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        blur.layer.borderWidth = 1
        addSubview(blur)

        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let iconView = UIImageView(image: UIImage(systemName: payload.type.iconName))
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.tintColor = payload.type.tintColor
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)

        let messageLabel = UILabel()
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.text = payload.message
        messageLabel.numberOfLines = 2
        messageLabel.textColor = .white
        messageLabel.font = UIFont.systemFont(ofSize: 14, weight: .medium)

        let stack = UIStackView(arrangedSubviews: [iconView, messageLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 10
        stack.alignment = .center
        blur.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private enum NativeCSVImportError: LocalizedError {
    case unreadableFile
    case emptyFile
    case missingDateColumn
    case noTransactions

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "Could not read the selected file."
        case .emptyFile:
            return "The selected file is empty."
        case .missingDateColumn:
            return "Could not find a date column in this CSV."
        case .noTransactions:
            return "No valid transactions were found."
        }
    }
}

#if canImport(SpendWiseNativeCore)
private enum NativePrototypeLaunchOptions {
    static var shouldPresent: Bool {
        let process = ProcessInfo.processInfo
        if process.arguments.contains("--native-prototype") {
            return true
        }
        if process.environment["SPENDWISE_NATIVE_PROTOTYPE"] == "1" {
            return true
        }
        if let bundleLaunchMode = Bundle.main.object(forInfoDictionaryKey: "SpendWiseLaunchMode") as? String {
            let normalizedMode = bundleLaunchMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalizedMode == "native" {
                return true
            }
            if normalizedMode == "web" {
                return false
            }
        }
        return UserDefaults.standard.bool(forKey: "spendwise.native.prototype.enabled")
    }
}

private enum SpendWiseNativeSecuritySettings {
    static let appLockEnabledDefaultsKey = "spendwise.biometric.enabled"
}

@available(iOS 17.0, *)
private struct SpendWiseNativePrototypeHostView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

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
    @State private var composerEntryType: EntryType = .expense
    @State private var editingExpense: Expense?
    @State private var planSegment: NativePlanView.Segment = .bills
    @State private var showCategoriesSheet = false
    @State private var toastManager = ToastManager()
    @State private var budgetAlertPreferences = BudgetAlertPreferencesStore()
    @State private var billReminderPreferences = BillReminderPreferencesStore()
    @State private var appLockEnabled = UserDefaults.standard.bool(forKey: SpendWiseNativeSecuritySettings.appLockEnabledDefaultsKey)
    @State private var isAppLocked = false
    @State private var shouldRequireUnlockOnActive = false
    @State private var isAuthenticatingAppLock = false
    @State private var appLockErrorMessage: String?
    @State private var pendingEntryToast: PendingEntryToast?
    @State private var isPreparingInitialExperience = false
    @State private var startupHydrationTask: Task<Void, Never>?
    @State private var lastBackgroundedAt: Date?
    @State private var showFirstLaunchOnboarding = false
    @State private var settingsCurrencyPickerToken = 0
    @State private var budgetEditPresentationToken = 0
    @State private var addBillPresentationToken = 0

    private let monthKey: String
    private let authService: any AuthActionService
    private let recurringService: any RecurringService & RecurringSkipService
    private let goalsService: any GoalsDataService
    private let categoryService: (any CategoryService)?
    private let categoryMigration: CategoryMigrationService?
    private let profilePhotoService: (any ProfilePhotoService)?

    init() {
        let useFirebase = FirebaseApp.app() != nil

        let authService: any AuthActionService
        let expensesService: any ExpensesService
        let recurringService: any RecurringService & RecurringSkipService
        let budgetService: any BudgetDataService
        let goalsService: any GoalsDataService
        var categoryService: (any CategoryService)?

        var profilePhotoService: (any ProfilePhotoService)?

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

        monthKey = initialMonth
        self.authService = authService
        self.recurringService = recurringService
        self.goalsService = goalsService
        self.categoryService = categoryService
        self.profilePhotoService = profilePhotoService
    }

    var body: some View {
        ZStack {
            content
            ToastOverlay(manager: toastManager)
            if isAppLocked {
                appLockOverlay
            }
        }
        .preferredColorScheme(.dark)
        .tint(Color(red: 10/255, green: 132/255, blue: 255/255))
        .task {
            await startBootstrap()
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
            Task {
                await syncBillReminders()
            }
        }
        .onChange(of: scenePhase) { _, nextPhase in
            if nextPhase == .background {
                lastBackgroundedAt = Date()
                lockAppIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task {
                await refreshBudgetAlertAuthorization()
                await refreshBillReminderAuthorization()
                await PushNotificationManager.shared.ensureAuthorizationAndRegister(promptIfNeeded: false)
                await handleDidBecomeActive()
                await refreshDataIfStale()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .spendWisePushNavigationRequested)) { note in
            guard let destination = note.userInfo?["destination"] as? String else { return }
            handlePushNavigation(destination)
        }
        .onReceive(NotificationCenter.default.publisher(for: ExpenseMutationCenter.notificationName)) { _ in
            Task {
                await syncBudgetAlerts()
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
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .onDisappear {
                    editingExpense = nil
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch stateStore.phase {
        case .authLoading:
            loadingView("Opening SpendWise…")

        case .dataLoading:
            loadingView("Syncing account…")

        case .authRequired:
            NativeAuthView(viewModel: authViewModel)

        case .ready:
            if isPreparingInitialExperience {
                loadingView("Opening Home…")
            } else {
                VStack(spacing: 0) {
                OfflineBanner()
                    .animation(.easeInOut(duration: 0.3), value: NetworkMonitor.shared.isConnected)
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
                        }
                    )
                    .onAppear {
                        dashboardViewModel.onBillActionCompleted = {
                            await syncBillReminders()
                        }
                        recurringCenterViewModel.onBillActionCompleted = {
                            await syncBillReminders()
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
                        toastManager: toastManager
                    )
                    .tabItem {
                        Label("Activity", systemImage: "list.bullet.rectangle.fill")
                    }
                    .tag(1)

                    NativePlanView(selectedSegment: $planSegment) {
                        NativeBudgetView(
                            viewModel: budgetViewModel,
                            userId: activeUserId ?? "",
                            currencyCode: activeProfile?.currency ?? "USD",
                            toastManager: toastManager,
                            editPresentationToken: budgetEditPresentationToken,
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
                        onDeleteAccount: { [authService] currentPassword in
                            guard let userId = activeUserId else { return }
                            try await authService.deleteAccount(
                                userId: userId,
                                currentPassword: currentPassword
                            )
                            try? await authService.signOut()
                            AnalyticsTracker.shared.track(.accountDeleted)
                            CrashReporter.shared.setUser(id: nil, email: nil, currency: nil)
                            await handleAuthChange(nil)
                        },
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
                            Task { _ = await authViewModel.signOut() }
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
                                    userInfo: [NSLocalizedDescriptionKey: "Profile photo uploads are unavailable right now."]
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
                        } : nil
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
                .tint(.white)
                .toolbarBackground(SpendWiseColors.background, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
                .toolbarColorScheme(.dark, for: .tabBar)
                .onAppear {
                    let appearance = UITabBarAppearance()
                    appearance.configureWithOpaqueBackground()
                    appearance.backgroundColor = UIColor(SpendWiseColors.background)
                    appearance.stackedLayoutAppearance.normal.iconColor = UIColor.white.withAlphaComponent(0.45)
                    appearance.stackedLayoutAppearance.normal.titleTextAttributes = [.foregroundColor: UIColor.white.withAlphaComponent(0.45)]
                    appearance.stackedLayoutAppearance.selected.iconColor = UIColor.white
                    appearance.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: UIColor.white]
                    UITabBar.appearance().standardAppearance = appearance
                    UITabBar.appearance().scrollEdgeAppearance = appearance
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
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(Color(red: 10/255, green: 132/255, blue: 255/255))

                Text("SpendWise Locked")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text("Unlock with \(appLockAvailability.label) to continue.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)

                if let appLockErrorMessage {
                    Text(appLockErrorMessage)
                        .font(.system(size: 13, weight: .medium))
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
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(minWidth: 140)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(Color(red: 10/255, green: 132/255, blue: 255/255))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isAuthenticatingAppLock)
            }
            .padding(28)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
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
                userInfo: [NSLocalizedDescriptionKey: "Authentication is unavailable on this device."]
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
                        userInfo: [NSLocalizedDescriptionKey: "Authentication failed."]
                    ))
                }
            }
        }
    }

    private func loadingView(_ message: String) -> some View {
        VStack(spacing: 14) {
            ProgressView()
                .tint(.white)
                .controlSize(.large)
            Text(message)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(Color(red: 255/255, green: 159/255, blue: 10/255))

            Text("Something went wrong")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text(message)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)

            Button {
                Task { await startBootstrap() }
            } label: {
                Text("Try Again")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color(red: 10/255, green: 132/255, blue: 255/255))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
            await PushNotificationManager.shared.bindUser(nil)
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
    }

    private func scheduleStartupHydration() {
        startupHydrationTask?.cancel()
        startupHydrationTask = Task {
            await refreshLoadedData()
        }
    }

    private func refreshLoadedData() async {
        guard let snapshot = bootstrapper.snapshot else { return }
        var didHavePartialFailure = false
        primeSession(from: snapshot)

        await refreshBudgetAlertAuthorization()
        await refreshBillReminderAuthorization()
        await PushNotificationManager.shared.bindUser(snapshot.userId)
        await PushNotificationManager.shared.ensureAuthorizationAndRegister(promptIfNeeded: false)

        do {
            activeProfile = try await authService.loadProfile(userId: snapshot.userId)
            configureTelemetryUser()
        } catch {
            CrashReporter.shared.record(error, context: "startup.load_profile")
            activeProfile = snapshot.profile
            didHavePartialFailure = true
        }

        activeProfilePhotoData = nil
        if await prepareStartupMaintenance(userId: snapshot.userId) {
            didHavePartialFailure = true
        }

        await categoryViewModel?.load(userId: snapshot.userId)
        if categoryViewModel?.errorMessage != nil {
            didHavePartialFailure = true
        }
        if let cats = categoryViewModel?.activeExpenseCategories {
            budgetViewModel.setCategories(cats)
        }
        if let allCats = categoryViewModel?.categories {
            dashboardViewModel.userCategories = allCats
            CategoryIcon.userCategories = allCats
        }

        do {
            try await dashboardViewModel.load(
                userId: snapshot.userId,
                month: snapshot.month,
                currencyCode: activeProfile?.currency ?? "USD"
            )
        } catch {
            CrashReporter.shared.record(error, context: "startup.load_dashboard")
            didHavePartialFailure = true
        }
        await expensesViewModel.load(
            userId: snapshot.userId,
            month: snapshot.month
        )
        if expensesViewModel.errorMessage != nil {
            didHavePartialFailure = true
        }
        await recurringCenterViewModel.load(userId: snapshot.userId)
        if recurringCenterViewModel.errorMessage != nil {
            didHavePartialFailure = true
        }
        await budgetViewModel.load(userId: snapshot.userId)
        if budgetViewModel.errorMessage != nil {
            didHavePartialFailure = true
        }
        await goalsViewModel.load(userId: snapshot.userId)
        if goalsViewModel.errorMessage != nil {
            didHavePartialFailure = true
        }

        await syncBudgetAlerts()
        await syncBillReminders()
        if didHavePartialFailure {
            toastManager.show("Some data couldn't refresh. Pull to retry from the affected screen.", style: .info)
        }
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
                await recurringCenterViewModel.applyCreatedRule(rule)
                createdRecurringRuleId = ruleId
                createdRecurringRule = rule
                draftToSave.recurringId = ruleId
            } catch {
                if isLikelyOfflineError(error) {
                    draftToSave.isRecurring = false
                    draftToSave.recurringFrequency = nil
                    draftToSave.recurringId = nil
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

        let success = await expensesViewModel.addExpense(userId: userId, draft: draftToSave)
        guard success else {
            if let createdRecurringRuleId {
                _ = await recurringCenterViewModel.deleteRule(userId: userId, ruleId: createdRecurringRuleId)
            }
            return false
        }

        if pendingEntryToast == nil {
            pendingEntryToast = PendingEntryToast(
                message: defaultEntryToastMessage(for: draftToSave, entryType: entryType),
                style: .success
            )
        }
        schedulePostEntrySync(recurringChanged: createdRecurringRule != nil)
        return true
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
            if draft.isRecurring {
                let resolvedFrequency = draft.recurringFrequency ?? existingRule?.frequency
                guard let resolvedFrequency else {
                    toastManager.show("Couldn't load the current recurring frequency. Please try again.", style: .error)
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
                    await recurringCenterViewModel.applyUpdatedRule(updatedRule)
                    patch.recurringId = ruleId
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
                    await recurringCenterViewModel.applyCreatedRule(newRule)
                    createdRuleId = ruleId
                    patch.recurringId = ruleId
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
                schedulePostEntrySync(recurringChanged: draft.isRecurring || existingExpense.recurringId != nil)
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
        return fallback.isEmpty ? "Operation failed." : fallback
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
                ? "Budget notifications are blocked. Open iPhone Settings if you want to enable them."
                : "Alerts are based on this device's latest synced budget data."
            budgetAlertPreferences.updateAuthorizationStatus(status, message: message)
            if budgetAlertPreferences.isEnabled && !status.isAuthorized {
                budgetAlertPreferences.isEnabled = false
            }
        }

        if !budgetAlertPreferences.isEnabled {
            if status == .denied {
                toastManager.show("Enable notifications in Settings to use budget alerts", style: .error)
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
                ? "Recurring reminders are blocked. Enable notifications in iPhone Settings."
                : "Bill reminders will fire for upcoming recurring expenses with quick actions."
            billReminderPreferences.updateAuthorizationStatus(status, message: message)
            if billReminderPreferences.isEnabled && !status.isAuthorized {
                billReminderPreferences.isEnabled = false
            }
        }

        if !billReminderPreferences.isEnabled {
            if status == .denied {
                toastManager.show("Enable notifications in Settings to use bill reminders", style: .error)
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

    private func handlePushNavigation(_ destination: String) {
        switch destination {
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
            NSLocalizedDescriptionKey: "Profile not found."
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
            NSLocalizedDescriptionKey: "Profile not found."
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
#endif
