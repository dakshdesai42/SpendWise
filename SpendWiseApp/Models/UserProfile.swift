import Foundation
import FirebaseFirestore

struct UserProfile: Identifiable, Codable, Equatable {
    @DocumentID var id: String?
    var uid: String
    var email: String?
    var displayName: String?
    var currentStreak: Int
    var longestStreak: Int
    var lastLogin: String?
    var homeCurrency: String
    var hostCurrency: String
    var achievements: [String]
    var hasSeenOnboarding: Bool

    init(
        id: String? = nil,
        uid: String,
        email: String? = nil,
        displayName: String? = nil,
        currentStreak: Int = 0,
        longestStreak: Int = 0,
        lastLogin: String? = nil,
        homeCurrency: String = "USD",
        hostCurrency: String = "USD",
        achievements: [String] = [],
        hasSeenOnboarding: Bool = false
    ) {
        self.id = id
        self.uid = uid
        self.email = email
        self.displayName = displayName
        self.currentStreak = currentStreak
        self.longestStreak = longestStreak
        self.lastLogin = lastLogin
        self.homeCurrency = homeCurrency
        self.hostCurrency = hostCurrency
        self.achievements = achievements
        self.hasSeenOnboarding = hasSeenOnboarding
    }
}

// MARK: - Firestore Conversion

extension UserProfile {
    init?(document: DocumentSnapshot) {
        guard let data = document.data() else { return nil }
        self.id = document.documentID
        self.uid = data["uid"] as? String ?? document.documentID
        self.email = data["email"] as? String
        self.displayName = data["displayName"] as? String
        self.currentStreak = data["currentStreak"] as? Int ?? 0
        self.longestStreak = data["longestStreak"] as? Int ?? 0
        self.lastLogin = data["lastLogin"] as? String
        self.homeCurrency = data["homeCurrency"] as? String ?? "USD"
        self.hostCurrency = data["hostCurrency"] as? String ?? "USD"
        self.achievements = data["achievements"] as? [String] ?? []
        self.hasSeenOnboarding = data["hasSeenOnboarding"] as? Bool ?? false
    }

    var firestoreData: [String: Any] {
        [
            "uid": uid,
            "email": email ?? "",
            "displayName": displayName ?? "",
            "currentStreak": currentStreak,
            "longestStreak": longestStreak,
            "lastLogin": lastLogin ?? "",
            "homeCurrency": homeCurrency,
            "hostCurrency": hostCurrency,
            "achievements": achievements,
            "hasSeenOnboarding": hasSeenOnboarding,
        ]
    }
}
