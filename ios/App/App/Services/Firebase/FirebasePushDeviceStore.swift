import Foundation
import FirebaseFirestore

struct PushDeviceRecord {
    let deviceId: String
    let fcmToken: String?
    let platform: String
    let bundleId: String
    let appVersion: String
    let buildNumber: String
    let localeIdentifier: String
    let timeZoneIdentifier: String
    let authorizationStatus: String
    let pushEnabled: Bool
    let nudgesEnabled: Bool

    var firestoreData: [String: Any] {
        var data: [String: Any] = [
            "deviceId": deviceId,
            "platform": platform,
            "bundleId": bundleId,
            "appVersion": appVersion,
            "buildNumber": buildNumber,
            "locale": localeIdentifier,
            "timeZone": timeZoneIdentifier,
            "authorizationStatus": authorizationStatus,
            "pushEnabled": pushEnabled,
            "nudgesEnabled": nudgesEnabled,
        ]

        if let fcmToken, !fcmToken.isEmpty {
            data["fcmToken"] = fcmToken
        } else {
            // Merge writes must explicitly remove old tokens.
            data["fcmToken"] = FieldValue.delete()
        }

        return data
    }
}

actor FirebasePushDeviceStore {
    private let db = Firestore.firestore()

    func upsertDeviceRegistration(userId: String, record: PushDeviceRecord) async throws {
        let ref = db.collection("users")
            .document(userId)
            .collection("devices")
            .document(record.deviceId)

        var data = record.firestoreData
        data["userId"] = userId
        data["updatedAt"] = FieldValue.serverTimestamp()
        data["lastSeenAt"] = FieldValue.serverTimestamp()

        try await ref.setData(data, merge: true)
    }

    /// Writes a queued notification the `deliverQueuedPushNotifications`
    /// Cloud Function picks up — the client's only way to exercise the full
    /// push pipeline against itself.
    func enqueueSelfTest(userId: String) async throws {
        try await db.collection("users")
            .document(userId)
            .collection("notificationQueue")
            .document()
            .setData([
                "userId": userId,
                "type": "self_test",
                "title": "SpendWise push test",
                "body": "Push notifications are working on this device.",
                "destination": "settings",
                "status": "queued",
                "sendAt": FieldValue.serverTimestamp(),
                "createdAt": FieldValue.serverTimestamp(),
            ])
    }

    func deleteDeviceRegistration(userId: String, deviceId: String) async throws {
        try await db.collection("users")
            .document(userId)
            .collection("devices")
            .document(deviceId)
            .delete()
    }
}
