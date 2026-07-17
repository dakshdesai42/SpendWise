import Foundation

// MARK: - Push notification health
//
// A self-diagnosis snapshot of the push pipeline, rendered in Settings so
// "notifications don't work" is debuggable from the device instead of from
// server logs: permission → APNs/FCM token → device registration → (via the
// test push) Cloud Function delivery.

public struct PushNotificationHealth: Equatable, Sendable {
    /// System permission: "authorized", "denied", "notDetermined", …
    public let authorizationStatus: String
    /// Whether an FCM token is currently held (the thing pushes are sent to).
    public let hasToken: Bool
    /// Last characters of the token, for support conversations.
    public let tokenSuffix: String?
    /// Whether the device is registered against a signed-in user.
    public let registeredForUser: Bool
    /// Last successful device-doc sync.
    public let lastSyncedAt: Date?
    /// Last device-doc sync failure, if the most recent attempt failed.
    public let lastSyncError: String?

    public init(
        authorizationStatus: String,
        hasToken: Bool,
        tokenSuffix: String?,
        registeredForUser: Bool,
        lastSyncedAt: Date?,
        lastSyncError: String?
    ) {
        self.authorizationStatus = authorizationStatus
        self.hasToken = hasToken
        self.tokenSuffix = tokenSuffix
        self.registeredForUser = registeredForUser
        self.lastSyncedAt = lastSyncedAt
        self.lastSyncError = lastSyncError
    }

    /// One-line verdict for the Settings row.
    public var verdict: String {
        if authorizationStatus == "denied" {
            return "Permission denied — enable in iPhone Settings"
        }
        if authorizationStatus == "notDetermined" {
            return "Permission not requested yet"
        }
        if !hasToken {
            return "No push token yet — try re-registering"
        }
        if !registeredForUser {
            return "Not registered — sign in required"
        }
        if let lastSyncError, !lastSyncError.isEmpty {
            return "Registration failing: \(lastSyncError)"
        }
        return "Ready"
    }

    public var isHealthy: Bool { verdict == "Ready" }
}
