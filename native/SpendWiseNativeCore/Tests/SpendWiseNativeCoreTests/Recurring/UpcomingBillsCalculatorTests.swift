import Foundation
import Testing
@testable import SpendWiseNativeCore

struct UpcomingBillsCalculatorTests {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func dayStrings(_ dates: [Date]) -> [String] {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return dates.map { formatter.string(from: $0) }
    }

    @Test
    func weeklyRulesProjectCorrectUpcomingDates() {
        let calculator = UpcomingBillsCalculator(calendar: calendar)

        let weeklyRule = RecurringRule(
            id: "rule-weekly",
            userId: "u1",
            note: "Gym",
            amount: Decimal(string: "20")!,
            category: "health",
            currency: "USD",
            frequency: .weekly,
            startDate: makeDate(2026, 3, 1)
        )

        let bills = calculator.calculate(
            rules: [weeklyRule],
            from: makeDate(2026, 3, 10),
            daysAhead: 14
        )

        #expect(dayStrings(bills.map(\.dueDate)) == ["2026-03-15", "2026-03-22"])
    }

    @Test
    func monthlyRulesClampEndOfMonthSafely() {
        let calculator = UpcomingBillsCalculator(calendar: calendar)

        let monthlyRule = RecurringRule(
            id: "rule-monthly",
            userId: "u1",
            note: "Rent",
            amount: Decimal(string: "950")!,
            category: "rent",
            currency: "USD",
            frequency: .monthly,
            startDate: makeDate(2026, 1, 31)
        )

        let bills = calculator.calculate(
            rules: [monthlyRule],
            from: makeDate(2026, 2, 1),
            daysAhead: 60
        )

        #expect(dayStrings(bills.map(\.dueDate)) == ["2026-02-28", "2026-03-31"])
    }

    @Test
    func inactiveRulesAreExcluded() {
        let calculator = UpcomingBillsCalculator(calendar: calendar)

        let inactiveRule = RecurringRule(
            id: "rule-inactive",
            userId: "u1",
            note: "Old Subscription",
            amount: Decimal(string: "12")!,
            category: "entertainment",
            currency: "USD",
            frequency: .monthly,
            startDate: makeDate(2026, 1, 5),
            isActive: false
        )

        let bills = calculator.calculate(
            rules: [inactiveRule],
            from: makeDate(2026, 2, 1),
            daysAhead: 30
        )

        #expect(bills.isEmpty)
    }

    @Test
    func dailyRulesAreProjectedAndSkipKeysAreExcluded() {
        let calculator = UpcomingBillsCalculator(calendar: calendar)

        let dailyRule = RecurringRule(
            id: "rule-daily",
            userId: "u1",
            note: "Coffee",
            amount: Decimal(string: "4")!,
            category: "food",
            currency: "USD",
            frequency: .daily,
            startDate: makeDate(2026, 3, 9)
        )

        let skipped = Set([
            "rule-daily:2026-03-11"
        ])

        let bills = calculator.calculate(
            rules: [dailyRule],
            from: makeDate(2026, 3, 10),
            daysAhead: 3,
            skippedOccurrenceKeys: skipped
        )

        #expect(dayStrings(bills.map(\.dueDate)) == ["2026-03-10", "2026-03-12", "2026-03-13"])
    }
}
