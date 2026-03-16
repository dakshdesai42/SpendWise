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
        let number = NSDecimalNumber(decimal: amount)
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        formatter.maximumFractionDigits = 2
        let base = formatter.string(from: number) ?? "$0.00"
        if showSign && type == .income {
            return "+\(base)"
        }
        return base
    }

    private var color: Color {
        type == .income ? SpendWiseColors.accentGreen : SpendWiseColors.textPrimary
    }
}

public struct CurrencyFormatter {
    public static func format(_ amount: Decimal, currencyCode: String = "USD") -> String {
        let number = NSDecimalNumber(decimal: amount)
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        formatter.maximumFractionDigits = 2
        return formatter.string(from: number) ?? "$0.00"
    }

    public static func symbol(for currencyCode: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        return formatter.currencySymbol ?? currencyCode
    }
}
#endif
