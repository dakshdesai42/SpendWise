import Foundation
import UserNotifications
import SpendWiseNativeCore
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
    private var lastSyncedAt: Date?
    private var lastSyncError: String?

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
        let normalized = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentFCMToken = normalized?.isEmpty == false ? normalized : nil
        await syncRegistration()
    }

    func didFailToRegisterForRemoteNotifications(message: String) async {
        currentFCMToken = nil
        await syncRegistration()
        lastSyncError = "Remote notification registration failed: \(message)"
    }

    func setInactivityNudgesEnabled(_ enabled: Bool) async {
        userDefaults.set(enabled, forKey: nudgesEnabledDefaultsKey)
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
            lastSyncedAt = Date()
            lastSyncError = nil
        } catch {
            lastSyncError = error.localizedDescription
            CrashReporter.shared.record(error, context: "push.upsert_device_registration")
            #if DEBUG
            print("[PushNotificationManager] Failed to upsert device registration: \(error.localizedDescription)")
            #endif
        }
    }

    /// Settings' self-diagnosis of the push pipeline.
    func healthSnapshot() async -> PushNotificationHealth {
        let settings = await notificationCenter.notificationSettings()
        let token = currentFCMToken ?? ""
        return PushNotificationHealth(
            authorizationStatus: authorizationStatusString(settings.authorizationStatus),
            hasToken: !token.isEmpty,
            tokenSuffix: token.isEmpty ? nil : String(token.suffix(6)),
            registeredForUser: boundUserId != nil,
            lastSyncedAt: lastSyncedAt,
            lastSyncError: lastSyncError
        )
    }

    /// End-to-end push self-test: queues a notification document that the
    /// SAME Cloud Function pipeline used by Split pushes delivers back to
    /// this user's devices (runs every 5 minutes). If the test arrives,
    /// the entire chain — device doc, FCM token, APNs key, functions —
    /// is proven working; if not, the queue doc's status/errorMessage
    /// says exactly which link failed.
    func sendTestPush() async -> String {
        guard let boundUserId else {
            return "Sign in first — pushes are registered per account."
        }
        await syncRegistration()
        guard let token = currentFCMToken, !token.isEmpty else {
            return "No push token yet. Check the permission above, then try again."
        }
        do {
            try await deviceStore.enqueueSelfTest(userId: boundUserId)
            return "Test queued — it should arrive as a push within 5 minutes. If it doesn't, check the Firebase function logs for 'self_test'."
        } catch {
            CrashReporter.shared.record(error, context: "push.self_test_enqueue")
            return "Couldn't queue the test: \(error.localizedDescription)"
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
