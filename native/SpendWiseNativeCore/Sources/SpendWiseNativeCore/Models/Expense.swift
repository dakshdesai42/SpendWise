import Foundation

public enum EntryType: String, Codable, Equatable, Sendable {
    case expense
    case income
}

public struct Expense: Equatable, Hashable, Codable, Identifiable, Sendable {
    public let id: String
    public var userId: String
    public var note: String
    public var merchant: String?
    public var merchantId: String?
    public var merchantNormalizedKey: String?
    public var merchantDomain: String?
    public var merchantIdentitySource: String?
    public var merchantIdentityConfidence: Double?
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
    /// The personal↔Split bridge. When this expense was split with friends,
    /// `splitShareAmount` is YOUR share of it — budget math counts that
    /// instead of the full amount (you fronted ₹2,000, but the dinner cost
    /// you ₹500). `splitExpenseId` links to the shared Split record.
    public var splitShareAmount: Decimal?
    public var splitExpenseId: String?

    public init(
        id: String,
        userId: String,
        note: String,
        merchant: String? = nil,
        merchantId: String? = nil,
        merchantNormalizedKey: String? = nil,
        merchantDomain: String? = nil,
        merchantIdentitySource: String? = nil,
        merchantIdentityConfidence: Double? = nil,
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
        recurringOccurrenceKey: String? = nil,
        splitShareAmount: Decimal? = nil,
        splitExpenseId: String? = nil
    ) {
        self.id = id
        self.userId = userId
        self.note = note
        self.merchant = merchant
        self.merchantId = merchantId
        self.merchantNormalizedKey = merchantNormalizedKey
        self.merchantDomain = merchantDomain
        self.merchantIdentitySource = merchantIdentitySource
        self.merchantIdentityConfidence = merchantIdentityConfidence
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
        self.splitShareAmount = splitShareAmount
        self.splitExpenseId = splitExpenseId
    }

    /// True when this expense is linked to a shared Split record.
    public var isSplitLinked: Bool { splitExpenseId != nil }

    /// What this expense costs YOU — the amount budget and spending math
    /// should count. Your share when split with friends, the full amount
    /// otherwise. A share can never exceed the recorded amount.
    public var budgetAmount: Decimal {
        guard let splitShareAmount, splitShareAmount >= 0 else { return amount }
        return min(splitShareAmount, amount)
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
