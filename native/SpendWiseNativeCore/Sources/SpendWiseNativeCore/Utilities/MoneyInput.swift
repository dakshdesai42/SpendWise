import Foundation

// MARK: - Money input parsing
//
// THE 100× BUG THIS RETIRES: every amount field used to strip commas and
// parse — correct for the app's own "1,250" grouping, catastrophic for a
// German-style decimal comma: "12,50" became 1250. One parser now decides
// each separator's role from the string itself (same logic the Splitwise
// importer uses for spreadsheet-mangled files), so both users get the
// number they typed.

public extension Decimal {
    /// Parses a user-typed amount, tolerant of either separator convention:
    /// "1234.56", "1,234.56", "12,50" → 12.5, "1.234,56" → 1234.56,
    /// "1,23,456.78" (lakh grouping) → 123456.78. Currency symbols and
    /// spaces are ignored. Empty/invalid input → nil.
    init?(moneyInput raw: String) {
        guard let value = SplitwiseImporter.parseDecimal(raw) else { return nil }
        self = value
    }
}
