import Foundation

public enum EntryType: String, Codable, Equatable, Sendable {
    case expense
    case income
}

public struct Expense: Equatable, Codable, Identifiable, Sendable {
    public let id: String
    public var userId: String
    public var note: String
    public var merchant: String?
    public var category: String
    public var categoryId: String?
    public var amount: Decimal
    public var amountHome: Decimal?
    public var exchangeRate: Decimal?
    public var currency: String
    public var date: Date
    public var month: String?
    public var type: EntryType
    public var isRecurring: Bool
    public var isAvoidable: Bool
    public var recurringId: String?
    public var recurringOccurrenceKey: String?

    public init(
        id: String,
        userId: String,
        note: String,
        merchant: String? = nil,
        category: String,
        categoryId: String? = nil,
        amount: Decimal,
        amountHome: Decimal? = nil,
        exchangeRate: Decimal? = nil,
        currency: String,
        date: Date,
        month: String? = nil,
        type: EntryType,
        isRecurring: Bool = false,
        isAvoidable: Bool = false,
        recurringId: String? = nil,
        recurringOccurrenceKey: String? = nil
    ) {
        self.id = id
        self.userId = userId
        self.note = note
        self.merchant = merchant
        self.category = category
        self.categoryId = categoryId
        self.amount = amount
        self.amountHome = amountHome
        self.exchangeRate = exchangeRate
        self.currency = currency
        self.date = date
        self.month = month
        self.type = type
        self.isRecurring = isRecurring
        self.isAvoidable = isAvoidable
        self.recurringId = recurringId
        self.recurringOccurrenceKey = recurringOccurrenceKey
    }

    /// Returns the amount in the user's home currency.
    /// Priority: amountHome > exchangeRate conversion > raw amount (only if same currency).
    /// For foreign-currency expenses with no conversion data, returns nil.
    public func resolvedHomeAmount(homeCurrency: String) -> Decimal? {
        if let amountHome { return amountHome }
        if currency.caseInsensitiveCompare(homeCurrency) == .orderedSame {
            return amount
        }
        if let rate = exchangeRate, rate > 0 {
            return amount * rate
        }
        return nil
    }
}
