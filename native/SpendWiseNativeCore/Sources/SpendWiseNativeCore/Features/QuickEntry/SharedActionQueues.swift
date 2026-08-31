import Foundation
@_exported import SpendWiseShared

public extension QuickEntryPayload {
    var entryType: EntryType {
        EntryType(rawValue: typeRawValue) ?? .expense
    }

    /// Typed convenience over the stored `typeRawValue`.
    ///
    /// `type` is deliberately NOT defaulted. `SpendWiseShared` already
    /// synthesises an init with the same shape whose `typeRawValue` defaults
    /// to "expense", so giving `type` a default too made every call that
    /// omitted both — `QuickEntryPayload(amount:merchant:)` — match both
    /// initializers equally well and fail to compile as `ambiguous use of
    /// 'init'`. Requiring `type` here keeps the two apart: pass an
    /// `EntryType` to reach this one, pass nothing to get the shared default.
    init(
        id: String = UUID().uuidString,
        amount: Decimal,
        merchant: String,
        categoryKey: String? = nil,
        type: EntryType,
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
            type: entryType,
            // The queue is at-least-once, so this draft can legitimately be
            // submitted twice (saved, then re-offered because the app died
            // before acknowledging). Carrying the payload id through makes the
            // second submission overwrite the first document rather than
            // create a duplicate expense.
            idempotencyKey: id
        )
    }
}
