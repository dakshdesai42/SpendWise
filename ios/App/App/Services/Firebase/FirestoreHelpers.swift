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

    static func toDecimal(_ value: Any?) -> Decimal? {
        if let num = value as? NSNumber {
            return num.decimalValue
        }
        if let dbl = value as? Double {
            return Decimal(dbl)
        }
        if let int = value as? Int {
            return Decimal(int)
        }
        if let int64 = value as? Int64 {
            return Decimal(int64)
        }
        return nil
    }

    static func toFirestoreNumber(_ decimal: Decimal) -> Double {
        NSDecimalNumber(decimal: decimal).doubleValue
    }

    static func toEntryType(_ value: Any?) -> EntryType {
        if let str = value as? String, str.lowercased() == "income" {
            return .income
        }
        return .expense
    }
}
