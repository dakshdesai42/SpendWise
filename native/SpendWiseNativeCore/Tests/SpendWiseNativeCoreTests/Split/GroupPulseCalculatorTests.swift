import Foundation
import Testing
@testable import SpendWiseNativeCore

/// Group Pulse: kind-aware stat tiles in the group's settlement currency.
struct GroupPulseCalculatorTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func group(kind: SplitGroupKind?, members: [String] = ["a", "b"], currency: String = "INR") -> SplitGroup {
        SplitGroup(
            id: "g1", name: "Goa", memberUids: members,
            memberNames: [:], createdBy: "a",
            currency: currency, kindRawValue: kind?.rawValue
        )
    }

    private func expense(
        amount: Decimal,
        createdAt: Date,
        description: String = "x",
        groupId: String? = "g1"
    ) -> SplitExpense {
        SplitExpense(
            id: UUID().uuidString, description: description, amount: amount,
            currency: "INR", paidBy: "a", participants: ["a", "b"],
            splitAmounts: ["a": amount / 2, "b": amount / 2],
            groupId: groupId, createdBy: "a", createdAt: createdAt
        )
    }

    private func stat(_ id: String, in pulse: GroupPulse) -> GroupPulseStat? {
        pulse.stats.first { $0.id == id }
    }

    // MARK: - Kind plumbing

    @Test
    func unknownOrMissingKindReadsAsOther() {
        #expect(group(kind: nil).kind == .other)
        var weird = group(kind: nil)
        weird.kindRawValue = "spaceship"
        #expect(weird.kind == .other)
    }

    @Test
    func kindRoundTripsThroughRawValue() {
        var g = group(kind: nil)
        g.kind = .trip
        #expect(g.kindRawValue == "trip")
        #expect(g.kind == .trip)
    }

    // MARK: - Pulse contents

    @Test
    func emptyGroupHasNoPulse() {
        let pulse = GroupPulseCalculator.pulse(
            group: group(kind: .trip), expenses: [], fallbackCurrency: "USD"
        )
        #expect(pulse.isEmpty)
    }

    @Test
    func expensesFromOtherGroupsAreIgnored() {
        let pulse = GroupPulseCalculator.pulse(
            group: group(kind: .trip),
            expenses: [expense(amount: 500, createdAt: date(2026, 7, 1), groupId: "other")],
            fallbackCurrency: "USD"
        )
        #expect(pulse.isEmpty)
    }

    @Test
    func pulseUsesGroupCurrencyWithFallback() {
        let withCurrency = GroupPulseCalculator.pulse(
            group: group(kind: .trip),
            expenses: [expense(amount: 100, createdAt: date(2026, 7, 1))],
            fallbackCurrency: "USD",
            calendar: calendar
        )
        #expect(withCurrency.currencyCode == "INR")

        var noCurrency = group(kind: .trip)
        noCurrency.currency = nil
        let fallback = GroupPulseCalculator.pulse(
            group: noCurrency,
            expenses: [expense(amount: 100, createdAt: date(2026, 7, 1))],
            fallbackCurrency: "USD",
            calendar: calendar
        )
        #expect(fallback.currencyCode == "USD")
    }

    @Test
    func tripPulseLeadsWithTotalAndIncludesPerDay() {
        let pulse = GroupPulseCalculator.pulse(
            group: group(kind: .trip),
            expenses: [
                expense(amount: 1000, createdAt: date(2026, 7, 1)),
                expense(amount: 2000, createdAt: date(2026, 7, 5)),
            ],
            fallbackCurrency: "USD",
            now: date(2026, 7, 5),
            calendar: calendar
        )
        #expect(pulse.stats.first?.id == "total")
        #expect(pulse.stats.first?.amount == 3000)
        // 3000 over 5 days (July 1–5 inclusive) = 600/day.
        let perDay = stat("perDay", in: pulse)
        #expect(perDay?.amount == 600)
        #expect(perDay?.caption == "5 days so far")
    }

    @Test
    func homePulseLeadsWithThisMonthAndComparesLastMonth() {
        let pulse = GroupPulseCalculator.pulse(
            group: group(kind: .home),
            expenses: [
                expense(amount: 900, createdAt: date(2026, 6, 10)),
                expense(amount: 1200, createdAt: date(2026, 7, 2)),
            ],
            fallbackCurrency: "USD",
            now: date(2026, 7, 5),
            calendar: calendar
        )
        #expect(pulse.stats.first?.id == "thisMonth")
        #expect(pulse.stats.first?.amount == 1200)
        let lastMonth = stat("lastMonth", in: pulse)
        #expect(lastMonth?.amount == 900)
        #expect(lastMonth?.caption == "spending up")
    }

    @Test
    func lastMonthTileHiddenWithoutHistory() {
        let pulse = GroupPulseCalculator.pulse(
            group: group(kind: .home),
            expenses: [expense(amount: 1200, createdAt: date(2026, 7, 2))],
            fallbackCurrency: "USD",
            now: date(2026, 7, 5),
            calendar: calendar
        )
        #expect(stat("lastMonth", in: pulse) == nil)
    }

    @Test
    func perPersonDividesAcrossRoster() {
        let pulse = GroupPulseCalculator.pulse(
            group: group(kind: .event, members: ["a", "b", "c", "d"]),
            expenses: [expense(amount: 2000, createdAt: date(2026, 7, 1))],
            fallbackCurrency: "USD",
            calendar: calendar
        )
        let perPerson = stat("perPerson", in: pulse)
        #expect(perPerson?.amount == 500)
        #expect(perPerson?.caption == "4 members")
    }

    @Test
    func biggestExpenseCarriesItsDescription() {
        let pulse = GroupPulseCalculator.pulse(
            group: group(kind: .trip),
            expenses: [
                expense(amount: 300, createdAt: date(2026, 7, 1), description: "Chai"),
                expense(amount: 8000, createdAt: date(2026, 7, 2), description: "Villa"),
            ],
            fallbackCurrency: "USD",
            calendar: calendar
        )
        let biggest = stat("biggest", in: pulse)
        #expect(biggest?.amount == 8000)
        #expect(biggest?.caption == "Villa")
    }

    @Test
    func singleDayTripCountsAsOneDay() {
        let span = GroupPulseCalculator.spanInDays(
            of: [expense(amount: 100, createdAt: date(2026, 7, 1))],
            calendar: calendar
        )
        #expect(span == 1)
    }

    @Test
    func settlementCurrencyConversionAppliesToTotals() {
        // 100 USD expense in an INR group at a frozen rate of 80 → ₹8,000.
        let usdExpense = SplitExpense(
            id: "e1", description: "Hotel", amount: 100, currency: "USD",
            paidBy: "a", participants: ["a", "b"],
            splitAmounts: ["a": 50, "b": 50],
            groupId: "g1", createdBy: "a", createdAt: date(2026, 7, 1),
            settlementCurrency: "INR", fxRateToSettlement: 80
        )
        let pulse = GroupPulseCalculator.pulse(
            group: group(kind: .event),
            expenses: [usdExpense],
            fallbackCurrency: "USD",
            calendar: calendar
        )
        #expect(pulse.stats.first?.amount == 8000)
    }
}
