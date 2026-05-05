import Foundation

public enum RecurringFrequency: String, Codable, Equatable, Sendable {
    case daily
    case weekly
    case monthly
    case yearly
}

public struct RecurringRule: Equatable, Codable, Identifiable, Sendable {
    public let id: String
    public var userId: String
    public var note: String
    public var amount: Decimal
    public var category: String
    public var categoryId: String?
    public var currency: String
    public var frequency: RecurringFrequency
    public var startDate: Date
    public var isActive: Bool
    public var createdAt: Date?

    public init(
        id: String,
        userId: String,
        note: String,
        amount: Decimal,
        category: String,
        categoryId: String? = nil,
        currency: String,
        frequency: RecurringFrequency,
        startDate: Date,
        isActive: Bool = true,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.userId = userId
        self.note = note
        self.amount = amount
        self.category = category
        self.categoryId = categoryId
        self.currency = currency
        self.frequency = frequency
        self.startDate = startDate
        self.isActive = isActive
        self.createdAt = createdAt
    }
}
