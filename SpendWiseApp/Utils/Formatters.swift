import Foundation

enum Formatters {

    // MARK: - Currency Formatting

    static func currency(_ amount: Double, code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 2

        // Use the symbol from our map for consistency
        if let info = Constants.currencyMap[code] {
            formatter.currencySymbol = info.symbol
        }

        return formatter.string(from: NSNumber(value: amount)) ?? "\(code) \(String(format: "%.2f", amount))"
    }

    static func currencyCompact(_ amount: Double, code: String) -> String {
        let symbol = Constants.currencyMap[code]?.symbol ?? code

        if amount >= 1_000_000 {
            return "\(symbol)\(String(format: "%.1fM", amount / 1_000_000))"
        } else if amount >= 1_000 {
            return "\(symbol)\(String(format: "%.1fK", amount / 1_000))"
        }
        return currency(amount, code: code)
    }

    // MARK: - Date Formatting

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE"
        return f
    }()

    static func date(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    static func shortDate(_ date: Date) -> String {
        shortDateFormatter.string(from: date)
    }

    static func month(_ date: Date) -> String {
        monthFormatter.string(from: date)
    }

    static func monthFromKey(_ key: String) -> String {
        guard let date = DateHelpers.dateFromMonthKey(key) else { return key }
        return monthFormatter.string(from: date)
    }

    static func dayName(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    // MARK: - Relative Time

    static func relativeTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: - Percentage

    static func percent(_ value: Double) -> String {
        "\(Int(value * 100))%"
    }

    static func percentOf(_ part: Double, total: Double) -> Double {
        guard total > 0 else { return 0 }
        return min(part / total, 1.0)
    }
}
