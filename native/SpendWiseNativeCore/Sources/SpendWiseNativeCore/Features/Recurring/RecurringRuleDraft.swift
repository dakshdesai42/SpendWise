import Foundation

public struct RecurringRuleDraft: Equatable, Sendable {
    public var ruleId: String?
    public var note: String
    public var amount: Decimal
    public var category: String
    public var categoryId: String?
    public var currency: String
    public var frequency: RecurringFrequency
    public var startDate: Date
    public var isActive: Bool

    public init(
        ruleId: String? = nil,
        note: String,
        amount: Decimal,
        category: String,
        categoryId: String? = nil,
        currency: String,
        frequency: RecurringFrequency = .monthly,
        startDate: Date,
        isActive: Bool = true
    ) {
        self.ruleId = ruleId
        self.note = note
        self.amount = amount
        self.category = category
        self.categoryId = categoryId
        self.currency = currency
        self.frequency = frequency
        self.startDate = startDate
        self.isActive = isActive
    }
}
