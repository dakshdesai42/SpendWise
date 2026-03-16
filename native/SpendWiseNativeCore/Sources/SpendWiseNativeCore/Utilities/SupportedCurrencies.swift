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
    public static let all: [CurrencyItem] = [
        CurrencyItem(code: "USD", name: "US Dollar", flag: "🇺🇸"),
        CurrencyItem(code: "EUR", name: "Euro", flag: "🇪🇺"),
        CurrencyItem(code: "GBP", name: "British Pound", flag: "🇬🇧"),
        CurrencyItem(code: "INR", name: "Indian Rupee", flag: "🇮🇳"),
        CurrencyItem(code: "CAD", name: "Canadian Dollar", flag: "🇨🇦"),
        CurrencyItem(code: "AUD", name: "Australian Dollar", flag: "🇦🇺"),
        CurrencyItem(code: "JPY", name: "Japanese Yen", flag: "🇯🇵"),
        CurrencyItem(code: "CNY", name: "Chinese Yuan", flag: "🇨🇳"),
        CurrencyItem(code: "SGD", name: "Singapore Dollar", flag: "🇸🇬"),
        CurrencyItem(code: "CHF", name: "Swiss Franc", flag: "🇨🇭"),
        CurrencyItem(code: "MXN", name: "Mexican Peso", flag: "🇲🇽"),
        CurrencyItem(code: "BRL", name: "Brazilian Real", flag: "🇧🇷"),
        CurrencyItem(code: "KRW", name: "South Korean Won", flag: "🇰🇷"),
        CurrencyItem(code: "SEK", name: "Swedish Krona", flag: "🇸🇪"),
        CurrencyItem(code: "NZD", name: "New Zealand Dollar", flag: "🇳🇿"),
        CurrencyItem(code: "AED", name: "UAE Dirham", flag: "🇦🇪"),
        CurrencyItem(code: "SAR", name: "Saudi Riyal", flag: "🇸🇦"),
        CurrencyItem(code: "ZAR", name: "South African Rand", flag: "🇿🇦"),
        CurrencyItem(code: "THB", name: "Thai Baht", flag: "🇹🇭"),
        CurrencyItem(code: "PHP", name: "Philippine Peso", flag: "🇵🇭"),
    ]
}
