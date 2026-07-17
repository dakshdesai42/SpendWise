import Foundation

// MARK: - WalletCategoryMapper
//
// Maps ISO 18245 merchant category codes (MCCs) from Apple Wallet
// transactions onto SpendWise's category keys. Coarse by design — the user
// confirms (and can override) the category in the review inbox, and those
// corrections are the eventual training signal for smarter suggestions.

public enum WalletCategoryMapper {
    /// SpendWise category key for a wallet transaction.
    public static func categoryKey(for transaction: WalletTransaction) -> String {
        switch transaction.kind {
        case .refund: return "refund"
        case .deposit: return "other"
        case .purchase: return categoryKey(forMCC: transaction.merchantCategoryCode)
        }
    }

    /// SpendWise category key for a raw MCC. Unknown / missing codes fall
    /// back to "other".
    public static func categoryKey(forMCC code: Int?) -> String {
        guard let code else { return "other" }

        switch code {
        // Airlines, rail, taxis, fuel, parking, tolls
        case 3000...3299, 4011...4789, 5541, 5542, 7511...7549:
            return "transport"

        // Groceries, restaurants, fast food, bars
        case 5411, 5422, 5441, 5451, 5462, 5499, 5811...5814:
            return "food"

        // Digital goods & app stores — recurring-shaped spend
        case 5815...5818, 4899:
            return "subscription"

        // Department stores, clothing, electronics, general retail
        case 5200...5399, 5611...5699, 5712...5735, 5912, 5921...5999:
            return "shopping"

        // Movies, events, recreation
        case 7829...7841, 7911...7999:
            return "entertainment"

        // Schools, tuition
        case 8211...8299:
            return "education"

        // Doctors, dentists, hospitals, labs
        case 8011...8099:
            return "health"

        // Rent / real-estate / lodging-as-housing
        case 6513:
            return "rent"

        default:
            return "other"
        }
    }
}
