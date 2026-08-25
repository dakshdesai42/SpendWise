#if canImport(SwiftUI)
import SwiftUI

public struct AmountText: View {
    private let amount: Decimal
    private let type: EntryType
    private let currencyCode: String
    private let font: Font
    private let showSign: Bool

    public init(
        amount: Decimal,
        type: EntryType = .expense,
        currencyCode: String = "USD",
        font: Font = SpendWiseFont.amount,
        showSign: Bool = false
    ) {
        self.amount = amount
        self.type = type
        self.currencyCode = currencyCode
        self.font = font
        self.showSign = showSign
    }

    public var body: some View {
        Text(formatted)
            .font(font)
            .foregroundStyle(color)
            // ONE PRIMITIVE, EVERY AMOUNT IN THE APP.
            //
            // Without this VoiceOver reads the raw glyphs — "$1,250.00" as
            // "dollar sign one comma two five zero" on some voices — and,
            // worse, income and expense sound identical because the only
            // thing distinguishing them is the COLOUR. A screen-reader user
            // could not tell money coming in from money going out.
            //
            // The `.currency` format style also gets the number spoken as an
            // amount rather than digit by digit.
            .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: Text {
        let value = Text(amount, format: .currency(code: currencyCode))
        return type == .income ? Text("Income, ") + value : value
    }

    private var formatted: String {
        let base = CurrencyFormatter.format(amount, currencyCode: currencyCode)
        if showSign && type == .income {
            return "+\(base)"
        }
        return base
    }

    private var color: Color {
        type == .income ? SpendWiseColors.accentGreen : SpendWiseColors.textPrimary
    }
}

// MARK: - CurrencyFormatter
//
// `NumberFormatter` construction is one of Foundation's most expensive
// allocations, and currency strings render dozens of times per frame on
// every screen. Formatters are cached per currency code behind a lock —
// this is the app's single hottest path.

public struct CurrencyFormatter {
    nonisolated(unsafe) private static var formatterCache: [String: NumberFormatter] = [:]
    private static let lock = NSLock()

    private static func formatter(for currencyCode: String) -> NumberFormatter {
        if let cached = formatterCache[currencyCode] { return cached }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        // NOT a hardcoded 2. Forcing two decimals showed ¥1,200.00 for a
        // currency with no minor unit, and — worse — truncated KWD, BHD and
        // OMR, which have three, so a 1.234 KWD expense rendered as 1.23.
        let digits = SupportedCurrencies.minorUnitDigits(for: currencyCode)
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        formatterCache[currencyCode] = formatter
        return formatter
    }

    public static func format(_ amount: Decimal, currencyCode: String = "USD") -> String {
        lock.lock()
        defer { lock.unlock() }
        let formatter = formatter(for: currencyCode)
        guard let formatted = formatter.string(from: NSDecimalNumber(decimal: amount)) else {
            // Last resort. The old fallback was the literal "$0.00", which
            // printed a dollar sign over an amount in some other currency and
            // silently replaced it with zero.
            return "\(formatter.currencySymbol ?? currencyCode)\(amount)"
        }
        return formatted
    }

    public static func symbol(for currencyCode: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter(for: currencyCode).currencySymbol ?? currencyCode
    }
}
#endif
