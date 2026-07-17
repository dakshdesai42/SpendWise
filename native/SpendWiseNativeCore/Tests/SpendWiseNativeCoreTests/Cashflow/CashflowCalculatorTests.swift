import Testing
import Foundation
@testable import SpendWiseNativeCore

@Suite("Cashflow calculator")
struct CashflowCalculatorTests {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func bill(_ amount: Decimal, due: Date) -> UpcomingBill {
        UpcomingBill(
            recurringRuleId: "r", dueDate: due, amount: amount,
            currency: "INR", category: "rent", categoryId: nil, note: "Rent"
        )
    }

    @Test("Horizon is this month's payday when still ahead")
    func horizonThisMonth() {
        let h = CashflowCalculator.nextHorizon(paydayDay: 18, from: date(2026, 7, 10), calendar: calendar)
        #expect(h.date == date(2026, 7, 18))
        #expect(h.isPayday)
    }

    @Test("Horizon rolls to next month once payday passed")
    func horizonNextMonth() {
        let h = CashflowCalculator.nextHorizon(paydayDay: 5, from: date(2026, 7, 10), calendar: calendar)
        #expect(h.date == date(2026, 8, 5))
    }

    @Test("Payday 31 clamps in short months")
    func horizonClamps() {
        let h = CashflowCalculator.nextHorizon(paydayDay: 31, from: date(2026, 2, 10), calendar: calendar)
        #expect(h.date == date(2026, 2, 28))
    }

    @Test("No payday falls back to month end")
    func horizonMonthEnd() {
        let h = CashflowCalculator.nextHorizon(paydayDay: nil, from: date(2026, 7, 10), calendar: calendar)
        #expect(h.date == date(2026, 8, 1))
        #expect(!h.isPayday)
    }

    @Test("The sentence math: budget − bills − expected − goal reserve + income")
    func verdictMath() {
        let profile = CashflowProfile(
            paydayDay: 18,
            expectedItems: [
                ExpectedCashflowItem(name: "Car service", amount: 1000, date: date(2026, 7, 15), isIncome: false),
                ExpectedCashflowItem(name: "Freelance", amount: 2000, date: date(2026, 7, 12), isIncome: true),
                // Beyond the horizon — ignored.
                ExpectedCashflowItem(name: "Later", amount: 500, date: date(2026, 7, 25), isIncome: false)
            ]
        )
        let verdict = CashflowCalculator.verdict(
            profile: profile,
            budgetRemaining: 10_000,
            upcomingBills: [
                bill(3000, due: date(2026, 7, 14)),
                bill(999, due: date(2026, 7, 20)) // beyond payday — ignored
            ],
            goalDailyReserve: 100,
            referenceDate: date(2026, 7, 10),
            calendar: calendar
        )

        #expect(verdict.daysToHorizon == 8)
        #expect(verdict.billsDue == 3000)
        #expect(verdict.expectedIncome == 2000)
        #expect(verdict.expectedPayments == 1000)
        #expect(verdict.goalReserve == 800)
        // 10000 + 2000 − 3000 − 1000 − 800 = 7200
        #expect(verdict.safeTotal == 7200)
        #expect(verdict.safePerDay == 900)
    }
}
