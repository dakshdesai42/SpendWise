import Foundation

public struct UpcomingBill: Equatable, Identifiable {
    public let id: String
    public let recurringRuleId: String
    public let dueDate: Date
    public let amount: Decimal
    public let currency: String
    public let category: String
    public let categoryId: String?
    public let note: String

    public init(
        recurringRuleId: String,
        dueDate: Date,
        amount: Decimal,
        currency: String,
        category: String,
        categoryId: String? = nil,
        note: String
    ) {
        self.recurringRuleId = recurringRuleId
        self.dueDate = dueDate
        self.amount = amount
        self.currency = currency
        self.category = category
        self.categoryId = categoryId
        self.note = note
        let interval = Int(dueDate.timeIntervalSince1970)
        self.id = "\(recurringRuleId)-\(interval)"
    }
}
