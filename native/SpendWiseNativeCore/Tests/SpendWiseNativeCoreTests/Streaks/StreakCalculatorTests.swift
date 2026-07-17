import Foundation
import Testing
@testable import SpendWiseNativeCore

/// Logging streak: consecutive days advance it, gaps reset it, and the
/// display value goes quiet (0) instead of showing a stale count.
struct StreakCalculatorTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    @Test
    func firstEverLogStartsAtOne() {
        let next = StreakCalculator.advance(
            StreakState(currentStreak: 0, longestStreak: 0, lastLogDate: nil),
            now: date(2026, 7, 6),
            calendar: calendar
        )
        #expect(next.currentStreak == 1)
        #expect(next.longestStreak == 1)
        #expect(next.lastLogDate != nil)
    }

    @Test
    func sameDayLogDoesNotDoubleCount() {
        let state = StreakState(currentStreak: 4, longestStreak: 9, lastLogDate: date(2026, 7, 6, hour: 8))
        let next = StreakCalculator.advance(state, now: date(2026, 7, 6, hour: 22), calendar: calendar)
        #expect(next.currentStreak == 4)
        #expect(next.longestStreak == 9)
    }

    @Test
    func consecutiveDayExtends() {
        let state = StreakState(currentStreak: 4, longestStreak: 4, lastLogDate: date(2026, 7, 5))
        let next = StreakCalculator.advance(state, now: date(2026, 7, 6), calendar: calendar)
        #expect(next.currentStreak == 5)
        #expect(next.longestStreak == 5)
    }

    @Test
    func gapResetsToOneButKeepsRecord() {
        let state = StreakState(currentStreak: 12, longestStreak: 12, lastLogDate: date(2026, 7, 1))
        let next = StreakCalculator.advance(state, now: date(2026, 7, 6), calendar: calendar)
        #expect(next.currentStreak == 1)
        #expect(next.longestStreak == 12)
    }

    @Test
    func effectiveStreakAliveTodayAndYesterday() {
        #expect(StreakCalculator.effectiveStreak(
            currentStreak: 7, lastLogDate: date(2026, 7, 6), now: date(2026, 7, 6), calendar: calendar
        ) == 7)
        #expect(StreakCalculator.effectiveStreak(
            currentStreak: 7, lastLogDate: date(2026, 7, 5), now: date(2026, 7, 6), calendar: calendar
        ) == 7)
        #expect(StreakCalculator.effectiveStreak(
            currentStreak: 7, lastLogDate: date(2026, 7, 3), now: date(2026, 7, 6), calendar: calendar
        ) == 0)
        #expect(StreakCalculator.effectiveStreak(
            currentStreak: 0, lastLogDate: nil, now: date(2026, 7, 6), calendar: calendar
        ) == 0)
    }

    @Test
    func atRiskOnlyWhenYesterdayWasTheLastLog() {
        #expect(StreakCalculator.isAtRisk(
            currentStreak: 5, lastLogDate: date(2026, 7, 5), now: date(2026, 7, 6), calendar: calendar
        ))
        #expect(!StreakCalculator.isAtRisk(
            currentStreak: 5, lastLogDate: date(2026, 7, 6), now: date(2026, 7, 6), calendar: calendar
        ))
        #expect(!StreakCalculator.isAtRisk(
            currentStreak: 1, lastLogDate: date(2026, 7, 5), now: date(2026, 7, 6), calendar: calendar
        ))
    }
}
