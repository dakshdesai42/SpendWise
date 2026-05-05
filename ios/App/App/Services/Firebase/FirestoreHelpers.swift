import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

enum FirestoreHelpers {
    static func toDate(_ value: Any?) -> Date? {
        if let ts = value as? Timestamp {
            return ts.dateValue()
        }
        if let str = value as? String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.date(from: str)
        }
        return nil
    }

    /// Converts a Firestore value to Decimal, rounded to 2 decimal places
    /// to avoid IEEE 754 floating-point artifacts (e.g. 23 → 23.0000001).
    static func toDecimal(_ value: Any?) -> Decimal? {
        let raw: Decimal?
        if let num = value as? NSNumber {
            raw = num.decimalValue
        } else if let dbl = value as? Double {
            raw = Decimal(dbl)
        } else if let int = value as? Int {
            raw = Decimal(int)
        } else if let int64 = value as? Int64 {
            raw = Decimal(int64)
        } else {
            raw = nil
        }
        guard let value = raw else { return nil }
        return roundToTwo(value)
    }

    static func toFirestoreNumber(_ decimal: Decimal) -> Double {
        NSDecimalNumber(decimal: roundToTwo(decimal)).doubleValue
    }

    /// Rounds a Decimal to 2 decimal places using standard (half-up) rounding.
    private static func roundToTwo(_ value: Decimal) -> Decimal {
        var result = Decimal()
        var mutable = value
        NSDecimalRound(&result, &mutable, 2, .plain)
        return result
    }

    static func toEntryType(_ value: Any?) -> EntryType {
        if let str = value as? String, str.lowercased() == "income" {
            return .income
        }
        return .expense
    }
}
