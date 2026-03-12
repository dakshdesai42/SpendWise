import Foundation

public enum EntryType: String, Codable, Equatable, Sendable {
    case expense
    case income
}

public struct Expense: Equatable, Codable, Identifiable {
    public let id: String
    public var userId: String
    public var note: String
    public var category: String
    public var amount: Decimal
    public var amountHome: Decimal?
    public var exchangeRate: Decimal?
    public var currency: String
    public var date: Date
    public var month: String?
    public var type: EntryType
    public var isRecurring: Bool
    public var recurringId: String?
    public var recurringOccurrenceKey: String?

    public init(
        id: String,
        userId: String,
        note: String,
        category: String,
        amount: Decimal,
        amountHome: Decimal? = nil,
        exchangeRate: Decimal? = nil,
        currency: String,
        date: Date,
        month: String? = nil,
        type: EntryType,
        isRecurring: Bool = false,
        recurringId: String? = nil,
        recurringOccurrenceKey: String? = nil
    ) {
        self.id = id
        self.userId = userId
        self.note = note
        self.category = category
        self.amount = amount
        self.amountHome = amountHome
        self.exchangeRate = exchangeRate
        self.currency = currency
        self.date = date
        self.month = month
        self.type = type
        self.isRecurring = isRecurring
        self.recurringId = recurringId
        self.recurringOccurrenceKey = recurringOccurrenceKey
    }
}
