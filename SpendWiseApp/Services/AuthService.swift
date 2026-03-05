import Foundation
import FirebaseAuth
import FirebaseFirestore
import GoogleSignIn
import GoogleSignInSwift

@MainActor
final class AuthService: ObservableObject {
    @Published var user: User?
    @Published var profile: UserProfile?
    @Published var isLoading = true
    @Published var authError: String?

    var isAuthenticated: Bool { user != nil }
    var userId: String? { user?.uid }

    private let db = Firestore.firestore()
    private var authListener: AuthStateDidChangeListenerHandle?

    init() {
        listenToAuthState()
    }

    deinit {
        if let handle = authListener {
            Auth.auth().removeStateDidChangeListener(handle)
        }
    }

    // MARK: - Auth State Listener

    private func listenToAuthState() {
        authListener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            guard let self else { return }
            self.user = user
            if let user {
                Task { await self.loadProfile(uid: user.uid) }
            } else {
                self.profile = nil
                self.isLoading = false
            }
        }
    }

    // MARK: - Sign Up

    func signUp(email: String, password: String, displayName: String, homeCurrency: String, hostCurrency: String) async throws {
        authError = nil
        let result = try await Auth.auth().createUser(withEmail: email, password: password)

        // Update display name
        let changeRequest = result.user.createProfileChangeRequest()
        changeRequest.displayName = displayName
        try await changeRequest.commitChanges()

        // Create user profile document
        let newProfile = UserProfile(
            uid: result.user.uid,
            email: email,
            displayName: displayName,
            homeCurrency: homeCurrency,
            hostCurrency: hostCurrency
        )

        try await db.collection("users").document(result.user.uid).setData(newProfile.firestoreData)
        self.profile = newProfile
    }

    // MARK: - Sign In

    func signIn(email: String, password: String) async throws {
        authError = nil
        let _ = try await Auth.auth().signIn(withEmail: email, password: password)
    }

    // MARK: - Google Sign In

    func signInWithGoogle() async throws {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootViewController = windowScene.windows.first?.rootViewController else {
            throw AuthError.noRootViewController
        }

        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: rootViewController)
        guard let idToken = result.user.idToken?.tokenString else {
            throw AuthError.missingIdToken
        }

        let credential = GoogleAuthProvider.credential(
            withIDToken: idToken,
            accessToken: result.user.accessToken.tokenString
        )

        let authResult = try await Auth.auth().signIn(with: credential)

        // Check if profile exists, create if not
        let docRef = db.collection("users").document(authResult.user.uid)
        let doc = try await docRef.getDocument()

        if !doc.exists {
            let newProfile = UserProfile(
                uid: authResult.user.uid,
                email: authResult.user.email,
                displayName: authResult.user.displayName
            )
            try await docRef.setData(newProfile.firestoreData)
        }
    }

    // MARK: - Sign Out

    func signOut() throws {
        try Auth.auth().signOut()
        GIDSignIn.sharedInstance.signOut()
        profile = nil
    }

    // MARK: - Load Profile

    func loadProfile(uid: String) async {
        do {
            let doc = try await db.collection("users").document(uid).getDocument()
            if doc.exists {
                self.profile = UserProfile(document: doc)
            } else {
                // Create minimal profile
                let minimal = UserProfile(uid: uid, email: user?.email)
                try await db.collection("users").document(uid).setData(minimal.firestoreData)
                self.profile = minimal
            }
        } catch {
            print("Error loading profile: \(error)")
        }
        isLoading = false
    }

    // MARK: - Update Profile

    func updateProfile(_ updates: [String: Any]) async throws {
        guard let uid = userId else { return }
        try await db.collection("users").document(uid).updateData(updates)
        await loadProfile(uid: uid)
    }

    func refreshProfile() async {
        guard let uid = userId else { return }
        await loadProfile(uid: uid)
    }
}

// MARK: - Auth Errors

enum AuthError: LocalizedError {
    case noRootViewController
    case missingIdToken

    var errorDescription: String? {
        switch self {
        case .noRootViewController: return "Unable to find root view controller"
        case .missingIdToken: return "Missing Google ID token"
        }
    }
}
