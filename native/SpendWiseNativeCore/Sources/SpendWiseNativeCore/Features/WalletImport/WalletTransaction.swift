import Foundation

// MARK: - WalletTransaction
//
// Platform-neutral snapshot of a transaction surfaced by Apple Wallet
// (FinanceKit). The FinanceKit types never leave the service layer — the rest
// of the app (view model, UI, tests) works with this struct so the feature is
// fully testable off-device and degrades cleanly where FinanceKit is
// unavailable (non-US regions, simulator, missing entitlement).

public struct WalletTransaction: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Card debit — a purchase. Suggested as an expense.
        case purchase
        /// Credit identified as a refund. Suggested as income.
        case refund
        /// Apple Cash incoming transfer / deposit. Suggested as income.
        case deposit
    }

    /// FinanceKit transaction UUID (stringified). Stable across fetches —
    /// used for dedupe and handled-state tracking.
    public let id: String
    /// Cleaned merchant name when FinanceKit provides one, else the raw
    /// transaction description.
    public var merchant: String
    /// Raw transaction description as it appears on the statement.
    public var rawDescription: String
    /// Always positive; `kind` carries direction.
    public var amount: Decimal
    public var currencyCode: String
    public var date: Date
    /// ISO 18245 merchant category code, when present.
    public var merchantCategoryCode: Int?
    public var kind: Kind

    public init(
        id: String,
        merchant: String,
        rawDescription: String,
        amount: Decimal,
        currencyCode: String,
        date: Date,
        merchantCategoryCode: Int? = nil,
        kind: Kind = .purchase
    ) {
        self.id = id
        self.merchant = merchant
        self.rawDescription = rawDescription
        self.amount = amount
        self.currencyCode = currencyCode
        self.date = date
        self.merchantCategoryCode = merchantCategoryCode
        self.kind = kind
    }
}

// MARK: - WalletImportCandidate
//
// A wallet transaction paired with SpendWise suggestions, awaiting user
// review in the import inbox.

public struct WalletImportCandidate: Identifiable, Equatable, Sendable {
    public let transaction: WalletTransaction
    /// Suggested SpendWise category key (e.g. "food", "transport").
    public let suggestedCategory: String
    public let suggestedType: EntryType

    public var id: String { transaction.id }

    public init(transaction: WalletTransaction, suggestedCategory: String, suggestedType: EntryType) {
        self.transaction = transaction
        self.suggestedCategory = suggestedCategory
        self.suggestedType = suggestedType
    }

    /// Builds the candidate with suggestions derived from the transaction.
    public init(transaction: WalletTransaction) {
        self.init(
            transaction: transaction,
            suggestedCategory: WalletCategoryMapper.categoryKey(for: transaction),
            suggestedType: transaction.kind == .purchase ? .expense : .income
        )
    }

    /// Converts the candidate into the standard entry-creation payload, with
    /// an optional category override picked by the user in the inbox.
    public func draft(categoryOverride: String? = nil) -> ExpenseDraft {
        ExpenseDraft(
            amount: transaction.amount,
            category: categoryOverride ?? suggestedCategory,
            note: "",
            merchant: MerchantNormalizer.normalizedDisplayName(
                from: transaction.merchant,
                category: categoryOverride ?? suggestedCategory
            ),
            date: transaction.date,
            currency: transaction.currencyCode,
            type: suggestedType
        )
    }
}
