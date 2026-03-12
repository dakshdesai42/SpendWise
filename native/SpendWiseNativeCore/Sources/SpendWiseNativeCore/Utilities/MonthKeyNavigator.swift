import Foundation

public enum MonthKeyNavigator {
    public static func date(from monthKey: String, calendar: Calendar = .current) -> Date? {
        let parts = monthKey.split(separator: "-")
        guard parts.count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              (1...12).contains(month) else {
            return nil
        }

        var components = DateComponents()
        components.calendar = calendar
        components.year = year
        components.month = month
        components.day = 1
        return calendar.date(from: components)
    }

    public static func previousMonth(from monthKey: String, calendar: Calendar = .current) -> String? {
        guard let date = date(from: monthKey, calendar: calendar),
              let previous = calendar.date(byAdding: .month, value: -1, to: date) else {
            return nil
        }
        return MonthKeyFormatter.monthKey(for: previous, calendar: calendar)
    }

    public static func nextMonth(from monthKey: String, calendar: Calendar = .current) -> String? {
        guard let date = date(from: monthKey, calendar: calendar),
              let next = calendar.date(byAdding: .month, value: 1, to: date) else {
            return nil
        }
        return MonthKeyFormatter.monthKey(for: next, calendar: calendar)
    }
}
