import Foundation

enum DateHelpers {

    private static let monthKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    // MARK: - Month Keys

    static func monthKey(from date: Date) -> String {
        monthKeyFormatter.string(from: date)
    }

    static func currentMonthKey() -> String {
        monthKey(from: Date())
    }

    static func dateFromMonthKey(_ key: String) -> Date? {
        monthKeyFormatter.date(from: key)
    }

    // MARK: - Day Keys

    static func dayKey(from date: Date) -> String {
        dayKeyFormatter.string(from: date)
    }

    // MARK: - Parse Date

    static func parseDate(_ value: Any) -> Date? {
        if let date = value as? Date { return date }
        if let string = value as? String {
            if let d = dayKeyFormatter.date(from: string) { return d }
            let iso = ISO8601DateFormatter()
            return iso.date(from: string)
        }
        if let number = value as? TimeInterval {
            return Date(timeIntervalSince1970: number)
        }
        return nil
    }

    // MARK: - Start/End of Day

    static func startOfDay(_ date: Date) -> Date {
        Calendar.current.startOfDay(for: date)
    }

    static func endOfDay(_ date: Date) -> Date {
        var components = DateComponents()
        components.day = 1
        components.second = -1
        return Calendar.current.date(byAdding: components, to: startOfDay(date)) ?? date
    }

    // MARK: - Week Boundaries

    static func startOfWeek(_ date: Date = Date()) -> Date {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return calendar.date(from: components) ?? date
    }

    static func startOfPreviousWeek(_ date: Date = Date()) -> Date {
        Calendar.current.date(byAdding: .weekOfYear, value: -1, to: startOfWeek(date)) ?? date
    }

    // MARK: - Month Arithmetic

    static func previousMonthKeys(count: Int, from date: Date = Date()) -> [String] {
        (0..<count).compactMap { offset in
            guard let d = Calendar.current.date(byAdding: .month, value: -offset, to: date) else { return nil }
            return monthKey(from: d)
        }
    }

    static func startOfMonth(_ date: Date) -> Date {
        let components = Calendar.current.dateComponents([.year, .month], from: date)
        return Calendar.current.date(from: components) ?? date
    }

    static func endOfMonth(_ date: Date) -> Date {
        guard let start = Calendar.current.date(byAdding: .month, value: 1, to: startOfMonth(date)) else { return date }
        return Calendar.current.date(byAdding: .second, value: -1, to: start) ?? date
    }

    // MARK: - Comparison

    static func isToday(_ date: Date) -> Bool {
        Calendar.current.isDateInToday(date)
    }

    static func isSameDay(_ a: Date, _ b: Date) -> Bool {
        Calendar.current.isDate(a, inSameDayAs: b)
    }

    static func daysUntil(_ date: Date) -> Int {
        let components = Calendar.current.dateComponents([.day], from: startOfDay(Date()), to: startOfDay(date))
        return components.day ?? 0
    }
}
