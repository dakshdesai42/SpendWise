import Foundation
@_exported import SpendWiseShared

public extension QuickEntryPayload {
    var entryType: EntryType {
        EntryType(rawValue: typeRawValue) ?? .expense
    }

    init(
        id: String = UUID().uuidString,
        amount: Decimal,
        merchant: String,
        categoryKey: String? = nil,
        type: EntryType = .expense,
        note: String = "",
        date: Date = Date()
    ) {
        self.init(
            id: id,
            amount: amount,
            merchant: merchant,
            categoryKey: categoryKey,
            typeRawValue: type.rawValue,
            note: note,
            date: date
        )
    }

    func draft() -> ExpenseDraft {
        let category = categoryKey ?? "other"
        return ExpenseDraft(
            amount: amount,
            category: category,
            note: note,
            merchant: merchant,
            date: date,
            currency: "",
            type: entryType
        )
    }
}
