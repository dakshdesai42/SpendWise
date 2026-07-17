import Foundation

// MARK: - CashflowCalculator
//
// Pure math for the sentence Home has been waiting to say:
//
//   "After known bills and goals, you can safely spend ₹4,200 until Jul 18."
//
// horizon   = next payday (or month end when no payday is set)
// available = budget remaining + expected income before the horizon
// spoken    = bills due before the horizon + expected payments + the daily
//             reserve your deadline goals need across those days
// safe      = available − spoken

public struct CashflowVerdict: Equatable, Sendable {
    public let safeTotal: Decimal
    public let safePerDay: Decimal
    public let horizonDate: Date
    /// "until Jul 18" (payday) or "until month end".
    public let horizonIsPayday: Bool
    public let daysToHorizon: Int
    // Receipts — every derived number carries its work.
    public let budgetRemaining: Decimal
    public let expectedIncome: Decimal
    public let billsDue: Decimal
    public let expectedPayments: Decimal
    public let goalReserve: Decimal
}

public enum CashflowCalculator {

    /// The date money next arrives. With no payday set, the horizon is the
    /// first day of next month (i.e. "until month end").
    public static func nextHorizon(
        paydayDay: Int?,
        from referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> (date: Date, isPayday: Bool) {
        let today = calendar.startOfDay(for: referenceDate)

        if let paydayDay {
            // This month's payday, clamped to short months; if it already
            // passed, next month's.
            if let thisMonth = clampedDate(day: paydayDay, sameMonthAs: today, calendar: calendar),
               thisMonth > today {
                return (thisMonth, true)
            }
            if let nextMonth = calendar.date(byAdding: .month, value: 1, to: today),
               let payday = clampedDate(day: paydayDay, sameMonthAs: nextMonth, calendar: calendar) {
                return (payday, true)
            }
        }

        // Month end fallback: first day of next month.
        var components = calendar.dateComponents([.year, .month], from: today)
        components.month = (components.month ?? 1) + 1
        components.day = 1
        let monthEnd = calendar.date(from: components) ?? today
        return (monthEnd, false)
    }

    public static func verdict(
        profile: CashflowProfile,
        budgetRemaining: Decimal,
        upcomingBills: [UpcomingBill],
        goalDailyReserve: Decimal,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> CashflowVerdict {
        let today = calendar.startOfDay(for: referenceDate)
        let horizon = nextHorizon(paydayDay: profile.paydayDay, from: referenceDate, calendar: calendar)
        let days = max(
            1,
            calendar.dateComponents([.day], from: today, to: horizon.date).day ?? 1
        )

        let billsDue = upcomingBills
            .filter { $0.dueDate >= today && $0.dueDate < horizon.date }
            .reduce(Decimal.zero) { $0 + $1.amount }

        let relevantItems = profile.expectedItems
            .filter { $0.date >= today && $0.date < horizon.date }
        let expectedIncome = relevantItems
            .filter(\.isIncome)
            .reduce(Decimal.zero) { $0 + $1.amount }
        let expectedPayments = relevantItems
            .filter { !$0.isIncome }
            .reduce(Decimal.zero) { $0 + $1.amount }

        let goalReserve = goalDailyReserve * Decimal(days)

        let safeTotal = budgetRemaining + expectedIncome
            - billsDue - expectedPayments - goalReserve
        let safePerDay = safeTotal / Decimal(days)

        return CashflowVerdict(
            safeTotal: safeTotal,
            safePerDay: safePerDay,
            horizonDate: horizon.date,
            horizonIsPayday: horizon.isPayday,
            daysToHorizon: days,
            budgetRemaining: budgetRemaining,
            expectedIncome: expectedIncome,
            billsDue: billsDue,
            expectedPayments: expectedPayments,
            goalReserve: goalReserve
        )
    }

    private static func clampedDate(day: Int, sameMonthAs anchor: Date, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.year, .month], from: anchor)
        guard let firstOfMonth = calendar.date(from: components),
              let range = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return nil
        }
        components.day = min(max(day, 1), range.count)
        return calendar.date(from: components)
    }
}
