#if canImport(SwiftUI)
import SwiftUI

// MARK: - MoneyStatusColumn
//
// The Splitwise-inspired right column every lean row shares: a tiny status
// word over the amount, colored by money direction. A row that uses this
// may show ONE identity (logo/name + one sub-line) on the left and this
// column on the right — nothing else. Density is enforced by the component.
struct MoneyStatusColumn: View {
    let label: String
    let amount: Decimal?
    let currencyCode: String
    var tint: Color = SpendWiseColors.textPrimary

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label)
                .font(SpendWiseFont.label)
                .foregroundStyle(amount == nil ? SpendWiseColors.textTertiary : tint.opacity(0.8))
                .lineLimit(1)

            if let amount {
                Text(CurrencyFormatter.format(amount, currencyCode: currencyCode))
                    .font(SpendWiseFont.moneyCallout)
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(amount.map { "\(label) \(CurrencyFormatter.format($0, currencyCode: currencyCode))" } ?? label)
    }
}
#endif
