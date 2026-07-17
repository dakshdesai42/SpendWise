import Foundation

public struct UserProfile: Equatable, Codable, Identifiable, Sendable {
    public let id: String
    public var displayName: String
    public var email: String
    public var currency: String
    public var photoURL: String?
    /// Logging streak: consecutive days with at least one entry. Stored on
    /// the user doc (shared with the web app); advanced by
    /// `StreakCalculator` when an expense is logged.
    public var currentStreak: Int
    public var longestStreak: Int
    public var lastLogDate: Date?

    public init(
        id: String,
        displayName: String,
        email: String,
        currency: String,
        photoURL: String? = nil,
        currentStreak: Int = 0,
        longestStreak: Int = 0,
        lastLogDate: Date? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.email = email
        self.currency = currency
        self.photoURL = photoURL
        self.currentStreak = currentStreak
        self.longestStreak = longestStreak
        self.lastLogDate = lastLogDate
    }
}
