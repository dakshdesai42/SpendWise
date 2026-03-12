import Foundation
import Testing
@testable import SpendWiseNativeCore

struct MonthKeyFormatterTests {
    @Test
    func monthKeyUsesYearMonthFormat() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let date = calendar.date(from: DateComponents(year: 2026, month: 3, day: 11))!
        #expect(MonthKeyFormatter.monthKey(for: date, calendar: calendar) == "2026-03")
    }

    @Test
    func monthKeyPadsSingleDigitMonth() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let date = calendar.date(from: DateComponents(year: 2027, month: 2, day: 1))!
        #expect(MonthKeyFormatter.monthKey(for: date, calendar: calendar) == "2027-02")
    }
}
