import Foundation
import UserNotifications
#if canImport(UIKit)
import UIKit
#endif
#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif

actor PushNotificationManager {
    static let shared = PushNotificationManager()

    private let notificationCenter: UNUserNotificationCenter
    private let userDefaults: UserDefaults
    private let bundle: Bundle
    private let deviceStore = FirebasePushDeviceStore()
    private let installationId: String
    private let nudgesEnabledDefaultsKey = "spendwise.push.nudges.enabled"
    private var boundUserId: String?
    private var currentFCMToken: String?

    init(
        notificationCenter: UNUserNotificationCenter = .current(),
        userDefaults: UserDefaults = .standard,
        bundle: Bundle = .main
    ) {
        self.notificationCenter = notificationCenter
        self.userDefaults = userDefaults
        self.bundle = bundle

        if let existing = userDefaults.string(forKey: "spendwise.push.installation-id"),
           !existing.isEmpty {
            installationId = existing
        } else {
            let newValue = UUID().uuidString.lowercased()
            userDefaults.set(newValue, forKey: "spendwise.push.installation-id")
            installationId = newValue
        }

        if userDefaults.object(forKey: nudgesEnabledDefaultsKey) == nil {
            userDefaults.set(true, forKey: nudgesEnabledDefaultsKey)
        }
    }

    func bindUser(_ userId: String?) async {
        let previousUserId = boundUserId
        boundUserId = userId

        if let previousUserId, previousUserId != userId {
            try? await deviceStore.deleteDeviceRegistration(
                userId: previousUserId,
                deviceId: installationId
            )
        }

        await syncRegistration()
    }

    func didReceiveFCMToken(_ token: String?) async {
        currentFCMToken = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        await syncRegistration()
    }

    func refreshRegistration() async {
        await syncRegistration()
    }

    @MainActor
    func ensureAuthorizationAndRegister(promptIfNeeded: Bool) async {
        let settings = await notificationCenter.notificationSettings()
        let status = settings.authorizationStatus

        if status == .notDetermined, promptIfNeeded {
            let granted = (try? await notificationCenter.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            if granted {
                UIApplication.shared.registerForRemoteNotifications()
            }
        } else if status == .authorized || status == .provisional || status == .ephemeral {
            UIApplication.shared.registerForRemoteNotifications()
        }

        await syncRegistration()
    }

    private func syncRegistration() async {
        guard let boundUserId else { return }

        let settings = await notificationCenter.notificationSettings()
        let status = authorizationStatusString(settings.authorizationStatus)
        let pushEnabled = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral

        let record = PushDeviceRecord(
            deviceId: installationId,
            fcmToken: currentFCMToken,
            platform: "ios",
            bundleId: bundle.bundleIdentifier ?? "com.spendwise42.app",
            appVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            buildNumber: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
            localeIdentifier: Locale.current.identifier,
            timeZoneIdentifier: TimeZone.current.identifier,
            authorizationStatus: status,
            pushEnabled: pushEnabled,
            nudgesEnabled: userDefaults.bool(forKey: nudgesEnabledDefaultsKey)
        )

        do {
            try await deviceStore.upsertDeviceRegistration(userId: boundUserId, record: record)
        } catch {
            print("[PushNotificationManager] Failed to upsert device registration: \(error.localizedDescription)")
        }
    }

    private func authorizationStatusString(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined:
            return "notDetermined"
        case .denied:
            return "denied"
        case .authorized:
            return "authorized"
        case .provisional:
            return "provisional"
        case .ephemeral:
            return "ephemeral"
        @unknown default:
            return "unknown"
        }
    }
}
