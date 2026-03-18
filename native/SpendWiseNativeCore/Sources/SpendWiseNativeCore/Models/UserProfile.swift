import Foundation

public struct UserProfile: Equatable, Codable, Identifiable, Sendable {
    public let id: String
    public var displayName: String
    public var email: String
    public var currency: String
    public var photoURL: String?

    public init(
        id: String,
        displayName: String,
        email: String,
        currency: String,
        photoURL: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.email = email
        self.currency = currency
        self.photoURL = photoURL
    }
}
