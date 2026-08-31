import Foundation

public enum MerchantCleanup {
    public static func cleanedDisplayName(for merchant: String) -> String {
        let trimmed = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return MerchantIdentityResolver.identity(forMerchant: trimmed)?.displayName ?? trimmed
    }
}

public struct ExpenseDraft: Equatable, Sendable {
    public var amount: Decimal
    public var amountHome: Decimal?
    public var exchangeRate: Decimal?
    public var category: String
    public var categoryId: String?
    public var note: String
    public var merchant: String
    public var date: Date
    public var currency: String
    public var type: EntryType
    public var isRecurring: Bool
    public var isAvoidable: Bool
    public var recurringFrequency: RecurringFrequency?
    public var recurringId: String?
    public var recurringOccurrenceKey: String?
    /// Stable identity for a draft that may be submitted MORE THAN ONCE.
    ///
    /// Entries raised outside the app (Siri, widget) are parked in a
    /// `SharedActionQueue` and applied on next activation. That queue is
    /// deliberately at-least-once: it holds an entry until the app confirms
    /// the save, so a crash mid-apply re-offers it rather than losing it. The
    /// cost is that an entry which was saved but not yet acknowledged comes
    /// back around.
    ///
    /// Carrying the queue's id here, and using it as the Firestore document
    /// id, makes that re-apply overwrite the SAME document instead of creating
    /// a second expense — so crash recovery costs nothing in duplicates.
    /// `nil` for drafts composed in-app, which are submitted once and get a
    /// fresh id.
    public var idempotencyKey: String?

    public init(
        amount: Decimal,
        amountHome: Decimal? = nil,
        exchangeRate: Decimal? = nil,
        category: String,
        categoryId: String? = nil,
        note: String,
        merchant: String = "",
        date: Date,
        currency: String,
        type: EntryType = .expense,
        isRecurring: Bool = false,
        isAvoidable: Bool = false,
        recurringFrequency: RecurringFrequency? = nil,
        recurringId: String? = nil,
        recurringOccurrenceKey: String? = nil,
        idempotencyKey: String? = nil
    ) {
        self.amount = amount
        self.amountHome = amountHome
        self.exchangeRate = exchangeRate
        self.category = category
        self.categoryId = categoryId
        self.note = note
        self.merchant = merchant
        self.date = date
        self.currency = currency
        self.type = type
        self.isRecurring = isRecurring
        self.isAvoidable = isAvoidable
        self.recurringFrequency = recurringFrequency
        self.recurringId = recurringId
        self.recurringOccurrenceKey = recurringOccurrenceKey
        self.idempotencyKey = idempotencyKey
    }
}

public struct ExpensePatch: Equatable, Sendable {
    public var amount: Decimal?
    public var amountHome: Decimal?
    public var exchangeRate: Decimal?
    public var category: String?
    public var categoryId: String?
    public var note: String?
    public var merchant: String?
    public var date: Date?
    public var currency: String?
    public var type: EntryType?
    public var isRecurring: Bool?
    public var isAvoidable: Bool?
    public var recurringId: String?
    public var recurringOccurrenceKey: String?

    public init(
        amount: Decimal? = nil,
        amountHome: Decimal? = nil,
        exchangeRate: Decimal? = nil,
        category: String? = nil,
        categoryId: String? = nil,
        note: String? = nil,
        merchant: String? = nil,
        date: Date? = nil,
        currency: String? = nil,
        type: EntryType? = nil,
        isRecurring: Bool? = nil,
        isAvoidable: Bool? = nil,
        recurringId: String? = nil,
        recurringOccurrenceKey: String? = nil
    ) {
        self.amount = amount
        self.amountHome = amountHome
        self.exchangeRate = exchangeRate
        self.category = category
        self.categoryId = categoryId
        self.note = note
        self.merchant = merchant
        self.date = date
        self.currency = currency
        self.type = type
        self.isRecurring = isRecurring
        self.isAvoidable = isAvoidable
        self.recurringId = recurringId
        self.recurringOccurrenceKey = recurringOccurrenceKey
    }
}
