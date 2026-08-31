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
        // This runs on the app-startup critical path: one Firestore read,
        // nothing else. The auth-email reconciliation below used to block
        // startup with a user.reload() round trip (plus a write when the
        // email changed) — it now runs in the background instead.
        let doc = try await db.collection("users").document(userId).getDocument()
        guard let data = doc.data() else {
            throw NSError(domain: "FirebaseAuthService", code: 404,
                          userInfo: [NSLocalizedDescriptionKey: "Profile not found."])
        }

        // Email is NOT stored on the (world-readable) profile doc — it lives
        // only in Firebase Auth. Read the signed-in user's OWN address from
        // there for display; other users' emails are never exposed.
        let authEmail = (Auth.auth().currentUser?.uid == userId ? Auth.auth().currentUser?.email : nil)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Backward compatibility: try "currency" first, fall back to legacy fields
        let currency = data["currency"] as? String
                     ?? data["hostCurrency"] as? String
                     ?? data["homeCurrency"] as? String
                     ?? "USD"
        return UserProfile(
            id: userId,
            displayName: data["displayName"] as? String ?? "User",
            email: authEmail,
            currency: currency,
            photoURL: data["photoURL"] as? String,
            currentStreak: (data["currentStreak"] as? NSNumber)?.intValue ?? 0,
            longestStreak: (data["longestStreak"] as? NSNumber)?.intValue ?? 0,
            lastLogDate: FirestoreHelpers.toDate(data["lastLogDate"])
        )
    }

    /// Persists the logging streak — the fields have lived on the user doc
    /// since signup; this is what finally writes to them.
    func updateStreak(userId: String, streak: StreakState) async throws {
        var payload: [String: Any] = [
            "currentStreak": streak.currentStreak,
            "longestStreak": streak.longestStreak,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
        if let lastLogDate = streak.lastLogDate {
            payload["lastLogDate"] = Timestamp(date: lastLogDate)
        }
        try await db.collection("users").document(userId).setData(payload, merge: true)
    }

    func updateProfile(
        userId: String,
        displayName: String,
        email: String,
        currentPassword: String?
    ) async throws -> ProfileUpdateResult {
        // Bound + single-line the name (matches the security-rules cap so the
        // write can't be rejected, and blocks spoofed multi-line names).
        let cleanDisplayName = Self.sanitizedDisplayName(
            displayName,
            fallback: ""
        )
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

        // Email is never written to the (owner-only) profile doc — it lives
        // only in Firebase Auth, updated via the verified email-change flow
        // above. Only display fields are persisted here.
        let updateData: [String: Any] = [
            "displayName": cleanDisplayName,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
        try await userRef.setData(updateData, merge: true)
        // Keep the public identity in sync so other users see the new name.
        try await upsertPublicProfile(uid: userId, displayName: cleanDisplayName, photoURL: nil)

        return ProfileUpdateResult(
            profile: UserProfile(
                id: userId,
                displayName: cleanDisplayName,
                email: isEmailChangeRequested ? currentEmail : cleanEmail,
                currency: currency,
                photoURL: photoURL,
                // Carry the streak through so a profile edit never zeroes
                // the in-memory chip.
                currentStreak: (existingData["currentStreak"] as? NSNumber)?.intValue ?? 0,
                longestStreak: (existingData["longestStreak"] as? NSNumber)?.intValue ?? 0,
                lastLogDate: FirestoreHelpers.toDate(existingData["lastLogDate"])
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

    func deleteAccount(userId: String, credential: AccountDeletionCredential) async throws {
        switch credential {
        case .password(let currentPassword):
            try await deleteAccount(userId: userId, currentPassword: currentPassword)

        case .apple(let idToken, let rawNonce, let authorizationCode):
            let user = try currentUser(expectedUserId: userId)
            // Firebase requires a recent sign-in for destructive operations;
            // the fresh Apple authorization from the delete sheet provides it.
            let oauthCredential = OAuthProvider.credential(
                providerID: .apple,
                idToken: idToken,
                rawNonce: rawNonce
            )
            _ = try await user.reauthenticate(with: oauthCredential)

            // Apple requires revoking Sign in with Apple tokens when the
            // account is deleted. Best-effort: revocation failing shouldn't
            // strand the user with a half-deleted account.
            if let authorizationCode, !authorizationCode.isEmpty {
                try? await Auth.auth().revokeToken(withAuthorizationCode: authorizationCode)
            }

            try await deleteUserData(userId: userId)
            try await deleteUser(user)
        }
    }

    /// True when the signed-in user can only prove identity via Apple
    /// (no password provider on the account).
    var currentAccountIsAppleOnly: Bool {
        guard let providers = Auth.auth().currentUser?.providerData else { return false }
        let ids = providers.map(\.providerID)
        return ids.contains("apple.com") && !ids.contains("password")
    }

    func signOut() async throws {
        try Auth.auth().signOut()
    }

    func signIn(email: String, password: String) async throws -> String {
        let result = try await Auth.auth().signIn(withEmail: email, password: password)
        try await ensureProfileDocuments(for: result.user)
        return result.user.uid
    }

    /// Normalize a display name for storage: single line, trimmed, and bounded
    /// to the 80-char cap the security rules enforce. Names render in other
    /// users' UIs and push notifications, so newlines/control characters are
    /// stripped to prevent spoofed multi-line "system" messages.
    static func sanitizedDisplayName(_ raw: String, fallback: String = "SpendWise User") -> String {
        let collapsed = raw
            .components(separatedBy: .newlines).joined(separator: " ")
            .components(separatedBy: .controlCharacters).joined()
            .trimmingCharacters(in: .whitespaces)
        let bounded = String(collapsed.prefix(80))
        return bounded.isEmpty ? fallback : bounded
    }

    /// Mirror the owner's name/photo into publicProfiles — the ONLY user data
    /// other signed-in people may read. Kept in sync on every profile write.
    private func upsertPublicProfile(uid: String, displayName: String?, photoURL: String?) async throws {
        var payload: [String: Any] = ["updatedAt": FieldValue.serverTimestamp()]
        if let displayName {
            payload["displayName"] = Self.sanitizedDisplayName(displayName)
        }
        if let photoURL, !photoURL.isEmpty {
            payload["photoURL"] = photoURL
        }
        try await db.collection("publicProfiles").document(uid).setData(payload, merge: true)
    }

    /// Older accounts can exist in Firebase Auth without the Firestore
    /// profile documents the native app expects. Repair only missing records
    /// at sign-in and never overwrite an existing user's data.
    @discardableResult
    private func ensureProfileDocuments(
        for user: User,
        preferredDisplayName: String? = nil
    ) async throws -> Bool {
        let userRef = db.collection("users").document(user.uid)
        let existing = try await userRef.getDocument()
        let existingData = existing.data() ?? [:]
        let cleanName = Self.sanitizedDisplayName(
            preferredDisplayName
                ?? existingData["displayName"] as? String
                ?? user.displayName
                ?? "SpendWise User"
        )

        if !existing.exists {
            try await userRef.setData([
                "displayName": cleanName,
                "currency": Locale.current.currency?.identifier ?? "USD",
                "currentStreak": 0,
                "longestStreak": 0,
                "lastLogDate": NSNull(),
                "achievements": [String](),
                "hasSeenOnboarding": false,
                "createdAt": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp(),
            ])
        }

        let publicRef = db.collection("publicProfiles").document(user.uid)
        let publicProfile = try await publicRef.getDocument()
        if !publicProfile.exists {
            try await upsertPublicProfile(
                uid: user.uid,
                displayName: cleanName,
                photoURL: existingData["photoURL"] as? String
            )
        }

        return !existing.exists
    }

    func signUp(email: String, password: String, displayName: String,
                currency: String) async throws -> String {
        let result = try await Auth.auth().createUser(withEmail: email, password: password)
        let uid = result.user.uid

        let cleanDisplayName = Self.sanitizedDisplayName(displayName)
        let changeRequest = result.user.createProfileChangeRequest()
        changeRequest.displayName = cleanDisplayName
        try await changeRequest.commitChanges()

        // No `email` here: it lives only in Firebase Auth, never on the
        // profile doc. Private fields (currency, streaks…) stay on the
        // owner-only users doc.
        try await db.collection("users").document(uid).setData([
            "displayName": cleanDisplayName,
            "currency": currency,
            "currentStreak": 0,
            "longestStreak": 0,
            "lastLogDate": NSNull(),
            "achievements": [String](),
            "hasSeenOnboarding": false,
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp(),
        ])
        // Public identity (name only at signup; photo comes later).
        try await upsertPublicProfile(uid: uid, displayName: cleanDisplayName, photoURL: nil)

        return uid
    }

    func sendPasswordReset(email: String) async throws {
        try await Auth.auth().sendPasswordReset(withEmail: email)
    }

    func signInWithApple(
        idToken: String,
        rawNonce: String,
        displayName: String?,
        email: String?
    ) async throws -> String {
        let credential = OAuthProvider.credential(
            providerID: .apple,
            idToken: idToken,
            rawNonce: rawNonce
        )
        let result = try await Auth.auth().signIn(with: credential)
        let user = result.user
        let uid = user.uid

        // Apple only shares the name on the FIRST authorization — persist it
        // now or lose it. Email is handled by Firebase Auth itself and is
        // never copied onto the world-readable profile doc.
        let resolvedName = displayName
            ?? user.displayName
            ?? "SpendWise User"

        if user.displayName == nil, displayName != nil {
            let changeRequest = user.createProfileChangeRequest()
            changeRequest.displayName = resolvedName
            try? await changeRequest.commitChanges()
        }

        // First-time Apple users have no Firestore profile yet — bootstrap
        // one exactly like the email sign-up path so the rest of the app
        // (currency, streaks, onboarding) behaves identically.
        let userRef = db.collection("users").document(uid)
        let createdProfile = try await ensureProfileDocuments(
            for: user,
            preferredDisplayName: resolvedName
        )
        if !createdProfile, displayName != nil || email != nil {
            // Re-authorization that still carried identity info — keep the
            // profile fresh without clobbering unrelated fields.
            var update: [String: Any] = ["updatedAt": FieldValue.serverTimestamp()]
            if let displayName {
                update["displayName"] = Self.sanitizedDisplayName(displayName)
            }
            try await userRef.setData(update, merge: true)
            if displayName != nil {
                try await upsertPublicProfile(uid: uid, displayName: displayName, photoURL: nil)
            }
        }

        return uid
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
        // Subcollections are independent — delete them concurrently instead
        // of serially (was ~11 sequential round-trip chains).
        let collections = [
            "expenses",
            "recurringExpenses",
            "recurringSkips",
            "budgets",
            "goals",
            "categories",
            "monthlySummaries",
            "devices",
            "notificationQueue",
            // `bankConnections` is NOT here. The rules deny client deletes on
            // it so that Plaid access is revoked server-side first;
            // `deletePlaidArtifactsIfPresent` above has already removed both
            // the connection documents and their tokens by this point.
            "friends",
        ]
        try await withThrowingTaskGroup(of: Void.self) { group in
            for collection in collections {
                group.addTask { [self] in
                    try await deleteCollection(userRef.collection(collection))
                }
            }
            // Split data lives in ROOT collections (not under users/{uid}), so
            // it isn't covered above. Delete everything this user authored —
            // the rules permit deleting your own `createdBy` docs — so account
            // deletion leaves none of their data behind. (Co-participants' views
            // of these shared records go away too, which is the correct
            // consequence of the user erasing their data.)
            for rootCollection in ["splitExpenses", "settlements", "splitGroups"] {
                group.addTask { [self] in
                    try await deleteQuery(db.collection(rootCollection).whereField("createdBy", isEqualTo: userId))
                }
            }
            try await group.waitForAll()
        }
        // Remove the public identity mirror too, so no name/photo is left
        // behind for other users to resolve.
        try? await db.collection("publicProfiles").document(userId).delete()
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

        // ONE SERVER CALL, AND IT MUST SUCCEED.
        //
        // The client cannot delete `bankConnections` or `plaidTokens` — the
        // rules forbid it, so that a live bank link is always revoked at Plaid
        // before its only revocation credential disappears. `/plaid/purge`
        // does both, for every connection, in one round trip.
        //
        // NOT best-effort. This used to be a per-connection `try?`, and the
        // loop below then tried to delete the `bankConnections` documents
        // itself — which the rules denied, failing the batch and aborting
        // `deleteUserData` before `deleteUser` ever ran. Anyone who had linked
        // a bank simply could not delete their account, and by then the other
        // ten collections were already gone. Letting this throw means deletion
        // either completes or reports honestly that it did not, and the user
        // can retry.
        try await FirebaseFunctionsClient.purgePlaidArtifacts(
            requesterUid: userRef.documentID
        )
    }

    private func deleteCollection(_ collection: CollectionReference, batchSize: Int = 200) async throws {
        try await deleteQuery(collection, batchSize: batchSize)
    }

    /// Batch-deletes every document matched by a query (used for both whole
    /// subcollections and `createdBy`-filtered root collections).
    private func deleteQuery(_ query: Query, batchSize: Int = 200) async throws {
        while true {
            let snapshot = try await query.limit(to: batchSize).getDocuments()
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
