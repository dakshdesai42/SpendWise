import Foundation
import FirebaseAuth
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseAuthService: AuthActionService {
    private let db = Firestore.firestore()

    func currentUserId() async throws -> String? {
        Auth.auth().currentUser?.uid
    }

    func loadProfile(userId: String) async throws -> UserProfile {
        let doc = try await db.collection("users").document(userId).getDocument()
        guard let data = doc.data() else {
            throw NSError(domain: "FirebaseAuthService", code: 404,
                          userInfo: [NSLocalizedDescriptionKey: "Profile not found."])
        }
        // Backward compatibility: try "currency" first, fall back to legacy fields
        let currency = data["currency"] as? String
                     ?? data["hostCurrency"] as? String
                     ?? data["homeCurrency"] as? String
                     ?? "USD"
        return UserProfile(
            id: userId,
            displayName: data["displayName"] as? String ?? "User",
            email: data["email"] as? String ?? "",
            currency: currency,
            photoURL: data["photoURL"] as? String
        )
    }

    func updateCurrency(userId: String, currency: String) async throws {
        try await db.collection("users").document(userId).updateData([
            "currency": currency,
            "updatedAt": FieldValue.serverTimestamp(),
        ])
    }

    func signOut() async throws {
        try Auth.auth().signOut()
    }

    func signIn(email: String, password: String) async throws -> String {
        let result = try await Auth.auth().signIn(withEmail: email, password: password)
        return result.user.uid
    }

    func signUp(email: String, password: String, displayName: String,
                currency: String) async throws -> String {
        let result = try await Auth.auth().createUser(withEmail: email, password: password)
        let uid = result.user.uid

        let changeRequest = result.user.createProfileChangeRequest()
        changeRequest.displayName = displayName
        try await changeRequest.commitChanges()

        try await db.collection("users").document(uid).setData([
            "displayName": displayName,
            "email": email,
            "currency": currency,
            "currentStreak": 0,
            "longestStreak": 0,
            "lastLogDate": NSNull(),
            "achievements": [String](),
            "hasSeenOnboarding": false,
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp(),
        ])

        return uid
    }

    func sendPasswordReset(email: String) async throws {
        try await Auth.auth().sendPasswordReset(withEmail: email)
    }
}
