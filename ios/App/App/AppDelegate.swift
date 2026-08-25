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
#if canImport(FirebaseAppCheck)
import FirebaseAppCheck
#endif
#if canImport(SpendWiseNativeCore)
import SwiftUI
import AppIntents
@preconcurrency import SpendWiseNativeCore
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
        // App Check: bind every Firestore/Functions request to a genuine,
        // unmodified instance of THIS app (App Attest in production, a debug
        // provider in DEBUG). Must be set BEFORE configure(). Inert until the
        // FirebaseAppCheck SPM product is added to the target + the app is
        // registered in the Firebase console → App Check.
        #if canImport(FirebaseAppCheck)
        AppCheck.setAppCheckProviderFactory(SpendWiseAppCheckProviderFactory())
        #endif
        FirebaseApp.configure()
        #if canImport(SpendWiseNativeCore)
        // Brand icons load through OUR backend, not straight from Google.
        // Fetching them per-device told Google, tied to each user's IP, which
        // brands that person transacts with and when they opened the app. The
        // catalog shows no logo at all until this is set, so forgetting it
        // degrades to category icons rather than silently leaking again.
        MerchantLogoCatalog.configureIconProxy(baseURL: SpendWiseBackendAPI.baseURL)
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
        #endif
        // Window creation lives in SceneDelegate (UIScene lifecycle) — the
        // app delegate keeps only process-level duties: Firebase, push
        // registration, notification categories, shortcut registration.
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
        Task {
            await PushNotificationManager.shared.didFailToRegisterForRemoteNotifications(
                message: error.localizedDescription
            )
        }
        #if DEBUG
        print("Push registration failed: \(error.localizedDescription)")
        #endif
    }
    #endif

    @available(iOS, introduced: 2.0, deprecated: 26.0)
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
        if let type = userInfo["type"] as? String {
            // Prefer the concrete group over the legacy "split" destination.
            switch type {
            case "split_expense_added", "split_expense_updated",
                 "split_expense_deleted", "split_settlement_recorded",
                 "split_group_created", "split_group_member_added",
                 "split_group_renamed":
                if let groupId = userInfo["groupId"] as? String, !groupId.isEmpty {
                    resolved = "group:\(groupId)"
                } else {
                    resolved = "split"
                }
            case "split_friend_request", "split_friend_accepted",
                 "split_group_deleted", "split_group_member_removed":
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

// activation). The app delegate above keeps process-level duties only.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    /// Opaque cover shown whenever the app leaves the foreground, so the
    /// app-switcher snapshot (and any over-the-shoulder glance during a task
    /// switch) never exposes balances or transactions.
    private var privacyCover: UIView?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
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

        // Code that still reads the app delegate's window keeps working.
        (UIApplication.shared.delegate as? AppDelegate)?.window = window

        // Cold-launch arrivals ride the connection options.
        if let shortcutItem = connectionOptions.shortcutItem {
            _ = handleShortcut(shortcutItem)
        }
        if let url = connectionOptions.urlContexts.first?.url {
            routeDeepLink(url)
        }
        if let activity = connectionOptions.userActivities.first,
           let destination = SpendWiseSpotlight.destination(for: activity) {
            NotificationCenter.default.post(
                name: .spendWisePushNavigationRequested,
                object: nil,
                userInfo: ["destination": destination]
            )
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        presentPrivacyCover()
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        #if canImport(SpendWiseNativeCore)
        SpendWiseUIKitAppearance.apply(SpendWiseUIKitAppearance.storedPreference, window: window)
        #endif
        dismissPrivacyCover()
    }

    /// Add a blurred, branded cover on top of everything. Called on
    /// `willResignActive`, which fires BEFORE iOS captures the multitasking
    /// snapshot — so the snapshot shows the cover, not the user's finances.
    private func presentPrivacyCover() {
        guard let window, privacyCover == nil else { return }

        let cover = UIView(frame: window.bounds)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.backgroundColor = .black

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))
        blur.frame = cover.bounds
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.addSubview(blur)

        let logo = UIImageView(image: UIImage(systemName: "lock.fill"))
        logo.tintColor = .white
        logo.contentMode = .scaleAspectFit
        logo.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(logo)
        NSLayoutConstraint.activate([
            logo.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            logo.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            logo.widthAnchor.constraint(equalToConstant: 44),
            logo.heightAnchor.constraint(equalToConstant: 44),
        ])

        window.addSubview(cover)
        privacyCover = cover
    }

    private func dismissPrivacyCover() {
        privacyCover?.removeFromSuperview()
        privacyCover = nil
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        // Spotlight result tapped while the app is running.
        guard let destination = SpendWiseSpotlight.destination(for: userActivity) else { return }
        NotificationCenter.default.post(
            name: .spendWisePushNavigationRequested,
            object: nil,
            userInfo: ["destination": destination]
        )
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url else { return }
        routeDeepLink(url)
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(handleShortcut(shortcutItem))
    }

    /// Widget / external deep links (spendwise://add etc.) route through the
    /// same navigation channel push notifications use.
    private func routeDeepLink(_ url: URL) {
        guard url.scheme == "spendwise" else { return }
        // spendwise://group/<id> (Live Activity) → the "group:<id>" channel.
        let destination: String
        if url.host == "group", !url.lastPathComponent.isEmpty, url.lastPathComponent != "group" {
            destination = "group:" + url.lastPathComponent
        } else if url.host == "add-friend", !url.lastPathComponent.isEmpty, url.lastPathComponent != "add-friend" {
            // Invite link: sends a friend request to the inviter.
            destination = "add-friend:" + url.lastPathComponent
        } else {
            destination = url.host ?? url.lastPathComponent
        }
        NotificationCenter.default.post(
            name: .spendWisePushNavigationRequested,
            object: nil,
            userInfo: ["destination": destination]
        )
    }

    /// Home-screen quick action ("Add Expense").
    private func handleShortcut(_ shortcutItem: UIApplicationShortcutItem) -> Bool {
        guard shortcutItem.type.hasSuffix(".addExpense") else { return false }
        NotificationCenter.default.post(
            name: .spendWisePushNavigationRequested,
            object: nil,
            userInfo: ["destination": "add"]
        )
        return true
    }
}


// MARK: - App Check provider factory
//
// App Attest on real devices in Release; a debug provider in DEBUG so the
// simulator and CI keep working (register the printed debug token in the
// Firebase console once). Guarded so the app still builds before the
// FirebaseAppCheck package is added.
#if canImport(FirebaseAppCheck)
final class SpendWiseAppCheckProviderFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        #if DEBUG
        return AppCheckDebugProvider(app: app)
        #else
        if #available(iOS 14.0, *) {
            return AppAttestProvider(app: app)
        }
        return DeviceCheckProvider(app: app)
        #endif
    }
}
#endif
