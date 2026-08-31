import Foundation
import Testing
@testable import SpendWiseNativeCore

struct SpendWiseNoticedCalculatorTests {
    private static let june10 = Date(timeIntervalSince1970: 1_780_000_000) // mid-2026

    private func budgetInsights(safeToday: Decimal) -> BudgetInsights {
        BudgetInsights(
            month: "2026-06", budget: 2000, spent: 1200, remaining: 800,
            progress: 0.6, projectedMonthEndSpend: 1900, projectedOverage: 0,
            safeToSpendToday: safeToday, averageDailySpend: 40,
            daysElapsed: 10, daysRemainingInclusive: 21, totalDaysInMonth: 30
        )
    }

    private func insight(_ category: String, percent: Double, up: Bool) -> MonthOverMonthInsight {
        MonthOverMonthInsight(
            category: category, previousAmount: 100,
            currentAmount: up ? 134 : 66,
            absoluteDelta: 34, percentChange: percent,
            direction: up ? .up : .down
        )
    }

    private func bill(_ name: String, daysAhead: Int, amount: Decimal = 10) -> UpcomingBill {
        UpcomingBill(
            recurringRuleId: name, dueDate: Date().addingTimeInterval(Double(daysAhead) * 86_400),
            amount: amount, currency: "USD", category: "subscription", note: name
        )
    }

    private func notices(
        budget: BudgetInsights? = nil,
        insights: [MonthOverMonthInsight] = [],
        bills: [UpcomingBill] = [],
        isCurrentMonth: Bool = true
    ) -> [SpendWiseNotice] {
        SpendWiseNoticedCalculator.notices(
            budgetInsights: budget,
            monthOverMonthInsights: insights,
            upcomingBills: bills,
            avoidableSpendSummary: nil,
            merchantInsights: [],
            monthlyRecap: nil,
            currencyCode: "USD",
            isCurrentMonth: isCurrentMonth
        )
    }

    @Test
    func pacingComesFirstAndOnlyForCurrentMonth() {
        let current = notices(budget: budgetInsights(safeToday: 18), insights: [insight("food", percent: 34, up: true)])
        #expect(current.first?.kind == .pacing)
        #expect(current.first?.text.contains("$18") == true)
        #expect(current.first?.text.contains("/day for the rest of") == true)

        // Browsing a past month: pacing is meaningless, category trend leads.
        let past = notices(budget: budgetInsights(safeToday: 18), insights: [insight("food", percent: 34, up: true)], isCurrentMonth: false)
        #expect(past.first?.kind == .categoryUp)
    }

    @Test
    func categoryTrendReadsNaturally() {
        let up = notices(insights: [insight("food", percent: 34, up: true)])
        #expect(up.first?.text == "You're spending 34% more on food than last month.")

        let down = notices(insights: [insight("transport", percent: 20, up: false)])
        #expect(down.first?.kind == .categoryDown)
        #expect(down.first?.text == "You're spending 20% less on transport than last month.")
    }

    @Test
    func smallCategoryMovesStayQuiet() {
        // Under 10% is noise, not a notice.
        let result = notices(insights: [insight("food", percent: 6, up: true)])
        #expect(result.isEmpty)
    }

    @Test
    func billGrammarHandlesOneTwoAndMany() {
        let one = notices(bills: [bill("Netflix", daysAhead: 2)])
        #expect(one.first?.text == "Netflix is due this week.")

        let two = notices(bills: [bill("Netflix", daysAhead: 2), bill("Spotify", daysAhead: 4)])
        #expect(two.first?.text == "Netflix and Spotify are due this week.")

        let many = notices(bills: [
            bill("Netflix", daysAhead: 1, amount: 15),
            bill("Spotify", daysAhead: 3, amount: 10),
            bill("iCloud", daysAhead: 5, amount: 3),
            bill("Gym", daysAhead: 6, amount: 30)
        ])
        // NOT `.first`. A bill due tomorrow earns its own, more urgent notice
        // ("Netflix ($15.00) is due tomorrow."), which correctly outranks the
        // weekly roundup — so this test has to ask for the notice it is
        // actually about rather than assume it leads.
        let weekly = many.first { $0.text.contains("due this week") }
        #expect(weekly?.text.contains("and 2 more are due this week") == true)
        #expect(weekly?.text.contains("$58") == true)
    }

    @Test
    func billsBeyondAWeekDoNotCount() {
        let result = notices(bills: [bill("Rent", daysAhead: 12)])
        #expect(result.isEmpty)
    }

    @Test
    func nothingNoticedMeansNoCard() {
        #expect(notices().isEmpty)
    }

    // MARK: - Split awareness

    private func splitExpense(daysAgo: Int, now: Date) -> SplitExpense {
        SplitExpense(
            id: UUID().uuidString, description: "Dinner", amount: 100, currency: "USD",
            paidBy: "me", participants: ["me", "fr"],
            splitAmounts: ["me": 50, "fr": 50], createdBy: "me",
            createdAt: now.addingTimeInterval(-Double(daysAgo) * 86_400)
        )
    }

    @Test
    func agedDebtSurfacesWithDayCountAndSplitDestination() {
        let now = Self.june10
        let result = SpendWiseNoticedCalculator.splitNotices(
            balances: [FriendBalance(friendUid: "fr", displayName: "Shreyank", netBalance: 50)],
            expenses: [splitExpense(daysAgo: 12, now: now)],
            settlements: [],
            currentUid: "me",
            currencyCode: "USD",
            now: now
        )
        #expect(result.count == 1)
        #expect(result.first?.kind == .splitOwedToYou)
        #expect(result.first?.destination == .splitTab)
        #expect(result.first?.text.contains("Shreyank") == true)
        #expect(result.first?.text.contains("12 days") == true)
    }

    @Test
    func freshDebtsStayQuiet() {
        let now = Self.june10
        let result = SpendWiseNoticedCalculator.splitNotices(
            balances: [FriendBalance(friendUid: "fr", displayName: "Shreyank", netBalance: 50)],
            expenses: [splitExpense(daysAgo: 3, now: now)],
            settlements: [],
            currentUid: "me",
            currencyCode: "USD",
            now: now
        )
        #expect(result.isEmpty)
    }

    @Test
    func settlementResetsTheDebtClock() {
        let now = Self.june10
        // Old expense (20 days ago) but settled 5 days ago; the only
        // expense newer than the settlement is 2 days old -> too fresh.
        let settled = SplitSettlement(
            id: "s1", fromUid: "fr", toUid: "me", amount: 50, currency: "USD",
            createdBy: "me", createdAt: now.addingTimeInterval(-5 * 86_400)
        )
        let result = SpendWiseNoticedCalculator.splitNotices(
            balances: [FriendBalance(friendUid: "fr", displayName: "Shreyank", netBalance: 50)],
            expenses: [splitExpense(daysAgo: 20, now: now), splitExpense(daysAgo: 2, now: now)],
            settlements: [settled],
            currentUid: "me",
            currencyCode: "USD",
            now: now
        )
        #expect(result.isEmpty)
    }
}
