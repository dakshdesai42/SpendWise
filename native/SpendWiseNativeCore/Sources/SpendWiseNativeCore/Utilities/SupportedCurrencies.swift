import Foundation

public struct CurrencyItem: Identifiable, Sendable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let flag: String

    public init(code: String, name: String, flag: String) {
        self.code = code
        self.name = name
        self.flag = flag
    }
}

public enum SupportedCurrencies {
    /// Common currencies first (fast for most users), then broad coverage so a
    /// trip anywhere — Thailand, Vietnam, anywhere — can be entered natively.
    public static let all: [CurrencyItem] = [
        // Most common
        CurrencyItem(code: "USD", name: "US Dollar", flag: "🇺🇸"),
        CurrencyItem(code: "EUR", name: "Euro", flag: "🇪🇺"),
        CurrencyItem(code: "GBP", name: "British Pound", flag: "🇬🇧"),
        CurrencyItem(code: "INR", name: "Indian Rupee", flag: "🇮🇳"),
        CurrencyItem(code: "CAD", name: "Canadian Dollar", flag: "🇨🇦"),
        CurrencyItem(code: "AUD", name: "Australian Dollar", flag: "🇦🇺"),
        CurrencyItem(code: "JPY", name: "Japanese Yen", flag: "🇯🇵"),
        CurrencyItem(code: "CNY", name: "Chinese Yuan", flag: "🇨🇳"),
        CurrencyItem(code: "CHF", name: "Swiss Franc", flag: "🇨🇭"),
        // Asia-Pacific
        CurrencyItem(code: "SGD", name: "Singapore Dollar", flag: "🇸🇬"),
        CurrencyItem(code: "HKD", name: "Hong Kong Dollar", flag: "🇭🇰"),
        CurrencyItem(code: "THB", name: "Thai Baht", flag: "🇹🇭"),
        CurrencyItem(code: "MYR", name: "Malaysian Ringgit", flag: "🇲🇾"),
        CurrencyItem(code: "IDR", name: "Indonesian Rupiah", flag: "🇮🇩"),
        CurrencyItem(code: "PHP", name: "Philippine Peso", flag: "🇵🇭"),
        CurrencyItem(code: "VND", name: "Vietnamese Dong", flag: "🇻🇳"),
        CurrencyItem(code: "KRW", name: "South Korean Won", flag: "🇰🇷"),
        CurrencyItem(code: "TWD", name: "New Taiwan Dollar", flag: "🇹🇼"),
        CurrencyItem(code: "NZD", name: "New Zealand Dollar", flag: "🇳🇿"),
        CurrencyItem(code: "PKR", name: "Pakistani Rupee", flag: "🇵🇰"),
        CurrencyItem(code: "BDT", name: "Bangladeshi Taka", flag: "🇧🇩"),
        CurrencyItem(code: "LKR", name: "Sri Lankan Rupee", flag: "🇱🇰"),
        CurrencyItem(code: "NPR", name: "Nepalese Rupee", flag: "🇳🇵"),
        // Middle East & Africa
        CurrencyItem(code: "AED", name: "UAE Dirham", flag: "🇦🇪"),
        CurrencyItem(code: "SAR", name: "Saudi Riyal", flag: "🇸🇦"),
        CurrencyItem(code: "QAR", name: "Qatari Riyal", flag: "🇶🇦"),
        CurrencyItem(code: "KWD", name: "Kuwaiti Dinar", flag: "🇰🇼"),
        CurrencyItem(code: "BHD", name: "Bahraini Dinar", flag: "🇧🇭"),
        CurrencyItem(code: "OMR", name: "Omani Rial", flag: "🇴🇲"),
        CurrencyItem(code: "ILS", name: "Israeli Shekel", flag: "🇮🇱"),
        CurrencyItem(code: "TRY", name: "Turkish Lira", flag: "🇹🇷"),
        CurrencyItem(code: "EGP", name: "Egyptian Pound", flag: "🇪🇬"),
        CurrencyItem(code: "ZAR", name: "South African Rand", flag: "🇿🇦"),
        CurrencyItem(code: "NGN", name: "Nigerian Naira", flag: "🇳🇬"),
        CurrencyItem(code: "KES", name: "Kenyan Shilling", flag: "🇰🇪"),
        CurrencyItem(code: "GHS", name: "Ghanaian Cedi", flag: "🇬🇭"),
        CurrencyItem(code: "MAD", name: "Moroccan Dirham", flag: "🇲🇦"),
        // Europe (non-euro)
        CurrencyItem(code: "SEK", name: "Swedish Krona", flag: "🇸🇪"),
        CurrencyItem(code: "NOK", name: "Norwegian Krone", flag: "🇳🇴"),
        CurrencyItem(code: "DKK", name: "Danish Krone", flag: "🇩🇰"),
        CurrencyItem(code: "PLN", name: "Polish Zloty", flag: "🇵🇱"),
        CurrencyItem(code: "CZK", name: "Czech Koruna", flag: "🇨🇿"),
        CurrencyItem(code: "HUF", name: "Hungarian Forint", flag: "🇭🇺"),
        CurrencyItem(code: "RON", name: "Romanian Leu", flag: "🇷🇴"),
        CurrencyItem(code: "ISK", name: "Icelandic Króna", flag: "🇮🇸"),
        CurrencyItem(code: "UAH", name: "Ukrainian Hryvnia", flag: "🇺🇦"),
        CurrencyItem(code: "RUB", name: "Russian Ruble", flag: "🇷🇺"),
        // Americas
        CurrencyItem(code: "MXN", name: "Mexican Peso", flag: "🇲🇽"),
        CurrencyItem(code: "BRL", name: "Brazilian Real", flag: "🇧🇷"),
        CurrencyItem(code: "ARS", name: "Argentine Peso", flag: "🇦🇷"),
        CurrencyItem(code: "CLP", name: "Chilean Peso", flag: "🇨🇱"),
        CurrencyItem(code: "COP", name: "Colombian Peso", flag: "🇨🇴"),
        CurrencyItem(code: "PEN", name: "Peruvian Sol", flag: "🇵🇪"),
    ]

    /// Lookup by ISO code (case-insensitive).
    public static func item(for code: String) -> CurrencyItem? {
        all.first { $0.code.caseInsensitiveCompare(code) == .orderedSame }
    }
}
