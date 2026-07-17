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
        formatter.maximumFractionDigits = 2
        formatterCache[currencyCode] = formatter
        return formatter
    }

    public static func format(_ amount: Decimal, currencyCode: String = "USD") -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter(for: currencyCode).string(from: NSDecimalNumber(decimal: amount)) ?? "$0.00"
    }

    public static func symbol(for currencyCode: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter(for: currencyCode).currencySymbol ?? currencyCode
    }
}
#endif
