import Foundation

public struct UserProfile: Equatable, Codable, Identifiable {
    public let id: String
    public var displayName: String
    public var email: String
    public var homeCurrency: String
    public var hostCurrency: String

    public init(
        id: String,
        displayName: String,
        email: String,
        homeCurrency: String,
        hostCurrency: String
    ) {
        self.id = id
        self.displayName = displayName
        self.email = email
        self.homeCurrency = homeCurrency
        self.hostCurrency = hostCurrency
    }
}
