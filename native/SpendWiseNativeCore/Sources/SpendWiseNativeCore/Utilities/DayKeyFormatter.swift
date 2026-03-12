import Foundation

public enum DayKeyFormatter {
    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let start = calendar.startOfDay(for: date)
        let year = calendar.component(.year, from: start)
        let month = calendar.component(.month, from: start)
        let day = calendar.component(.day, from: start)
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
