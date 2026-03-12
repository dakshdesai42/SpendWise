import Foundation
import Testing
@testable import SpendWiseNativeCore

struct MonthKeyNavigatorTests {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    @Test
    func previousAndNextMonthCrossYearCorrectly() {
        let previous = MonthKeyNavigator.previousMonth(from: "2026-01", calendar: calendar)
        let next = MonthKeyNavigator.nextMonth(from: "2025-12", calendar: calendar)

        #expect(previous == "2025-12")
        #expect(next == "2026-01")
    }

    @Test
    func invalidMonthKeyReturnsNil() {
        #expect(MonthKeyNavigator.date(from: "2026-13", calendar: calendar) == nil)
        #expect(MonthKeyNavigator.nextMonth(from: "bad-value", calendar: calendar) == nil)
    }
}
