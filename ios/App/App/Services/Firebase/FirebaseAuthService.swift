import Foundation
import FirebaseAuth
import FirebaseFirestore
import FirebaseStorage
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
        let liveEmail = try? await currentEmailFromAuthIfAvailable(userId: userId)
        let storedEmail = (data["email"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if let liveEmail, !liveEmail.isEmpty, liveEmail != storedEmail {
            try? await db.collection("users").document(userId).setData([
                "email": liveEmail,
                "updatedAt": FieldValue.serverTimestamp(),
            ], merge: true)
        }
        // Backward compatibility: try "currency" first, fall back to legacy fields
        let currency = data["currency"] as? String
                     ?? data["hostCurrency"] as? String
                     ?? data["homeCurrency"] as? String
                     ?? "USD"
        return UserProfile(
            id: userId,
            displayName: data["displayName"] as? String ?? "User",
            email: liveEmail ?? data["email"] as? String ?? "",
            currency: currency,
            photoURL: data["photoURL"] as? String
        )
    }

    func updateProfile(
        userId: String,
        displayName: String,
        email: String,
        currentPassword: String?
    ) async throws -> ProfileUpdateResult {
        let cleanDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanDisplayName.isEmpty else {
            throw validationError("Display name is required.")
        }

        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanEmail.contains("@"), cleanEmail.contains(".") else {
            throw validationError("Enter a valid email address.")
        }

        let user = try currentUser(expectedUserId: userId)
        let userRef = db.collection("users").document(userId)
        let existingDoc = try await userRef.getDocument()
        let existingData = existingDoc.data() ?? [:]
        let currency = existingData["currency"] as? String
            ?? existingData["hostCurrency"] as? String
            ?? existingData["homeCurrency"] as? String
            ?? "USD"
        let photoURL = existingData["photoURL"] as? String

        let currentEmail = (user.email ?? existingData["email"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let isEmailChangeRequested = cleanEmail != currentEmail

        if isEmailChangeRequested {
            guard !currentEmail.isEmpty else {
                throw validationError("This account cannot change email from the app.")
            }
            let password = currentPassword?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !password.isEmpty else {
                throw validationError("Enter your current password to change your email.")
            }
            try await reauthenticate(user: user, email: currentEmail, password: password)
            try await sendEmailVerificationBeforeUpdatingEmail(for: user, to: cleanEmail)
        }

        if cleanDisplayName != (user.displayName ?? "") {
            try await updateDisplayName(for: user, to: cleanDisplayName)
        }

        var updateData: [String: Any] = [
            "displayName": cleanDisplayName,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
        if !isEmailChangeRequested {
            updateData["email"] = cleanEmail
        }
        try await userRef.setData(updateData, merge: true)

        return ProfileUpdateResult(
            profile: UserProfile(
                id: userId,
                displayName: cleanDisplayName,
                email: isEmailChangeRequested ? currentEmail : cleanEmail,
                currency: currency,
                photoURL: photoURL
            ),
            pendingEmailVerificationAddress: isEmailChangeRequested ? cleanEmail : nil
        )
    }

    func updateCurrency(userId: String, currency: String) async throws {
        try await db.collection("users").document(userId).updateData([
            "currency": currency,
            "updatedAt": FieldValue.serverTimestamp(),
        ])
    }

    func updatePassword(currentPassword: String, newPassword: String) async throws {
        let cleanCurrentPassword = currentPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCurrentPassword.isEmpty else {
            throw validationError("Current password is required.")
        }
        guard newPassword.count >= 6 else {
            throw validationError("New password must be at least 6 characters.")
        }
        guard newPassword != cleanCurrentPassword else {
            throw validationError("Choose a different password.")
        }

        let user = try currentUser()
        guard let email = user.email?.trimmingCharacters(in: .whitespacesAndNewlines),
              !email.isEmpty else {
            throw validationError("This account cannot change password from the app.")
        }

        try await reauthenticate(user: user, email: email, password: cleanCurrentPassword)
        try await updatePassword(for: user, to: newPassword)
    }

    func deleteAccount(userId: String, currentPassword: String) async throws {
        let cleanPassword = currentPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPassword.isEmpty else {
            throw validationError("Current password is required.")
        }

        let user = try currentUser(expectedUserId: userId)
        guard let email = user.email?.trimmingCharacters(in: .whitespacesAndNewlines),
              !email.isEmpty else {
            throw validationError("This account cannot be deleted from the app.")
        }

        try await reauthenticate(user: user, email: email, password: cleanPassword)
        try await deleteUserData(userId: userId)
        try await deleteUser(user)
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

    private func currentUser(expectedUserId: String? = nil) throws -> User {
        guard let user = Auth.auth().currentUser else {
            throw validationError("Please sign in again to manage your account.")
        }
        if let expectedUserId, user.uid != expectedUserId {
            throw validationError("This session does not match the active account.")
        }
        return user
    }

    private func reauthenticate(user: User, email: String, password: String) async throws {
        let credential = EmailAuthProvider.credential(withEmail: email, password: password)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            user.reauthenticate(with: credential) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func sendEmailVerificationBeforeUpdatingEmail(for user: User, to email: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            user.sendEmailVerification(beforeUpdatingEmail: email) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func currentEmailFromAuthIfAvailable(userId: String) async throws -> String? {
        guard let user = Auth.auth().currentUser, user.uid == userId else {
            return nil
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            user.reload { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
        return user.email?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private func updateDisplayName(for user: User, to displayName: String) async throws {
        let request = user.createProfileChangeRequest()
        request.displayName = displayName
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            request.commitChanges { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func updatePassword(for user: User, to password: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            user.updatePassword(to: password) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func deleteUser(_ user: User) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            user.delete { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func deleteUserData(userId: String) async throws {
        let userRef = db.collection("users").document(userId)
        try await deleteProfilePhotoIfPresent(userId: userId)
        try await deletePlaidArtifactsIfPresent(userRef: userRef)
        for collection in [
            "expenses",
            "recurringExpenses",
            "recurringSkips",
            "budgets",
            "goals",
            "categories",
            "monthlySummaries",
            "devices",
            "notificationQueue",
            "bankConnections",
        ] {
            try await deleteCollection(userRef.collection(collection))
        }
        try await userRef.delete()
    }

    private func deleteProfilePhotoIfPresent(userId: String) async throws {
        let ref = Storage.storage().reference(withPath: "profilePhotos/\(userId).jpg")
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                ref.delete { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                }
            }
        } catch {
            let nsError = error as NSError
            let errorCode = StorageErrorCode(rawValue: nsError.code)
            if errorCode != .objectNotFound {
                throw error
            }
        }
    }

    private func deletePlaidArtifactsIfPresent(userRef: DocumentReference) async throws {
        let connections = try await userRef.collection("bankConnections").getDocuments()
        guard !connections.documents.isEmpty else { return }

        let batch = db.batch()
        for document in connections.documents {
            batch.deleteDocument(userRef.collection("plaidTokens").document(document.documentID))
        }
        try await batch.commit()
    }

    private func deleteCollection(_ collection: CollectionReference, batchSize: Int = 200) async throws {
        while true {
            let snapshot = try await collection.limit(to: batchSize).getDocuments()
            let documents = snapshot.documents
            guard !documents.isEmpty else { return }

            let batch = db.batch()
            for document in documents {
                batch.deleteDocument(document.reference)
            }
            try await batch.commit()

            if documents.count < batchSize {
                return
            }
        }
    }

    private func validationError(_ message: String) -> NSError {
        NSError(
            domain: "FirebaseAuthService",
            code: 400,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}
