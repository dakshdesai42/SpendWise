import Foundation
import Testing
@testable import SpendWiseNativeCore

struct CurrencySafeDashboardCalculatorsTests {
    private func entry(
        _ id: String,
        amount: Decimal,
        amountHome: Decimal? = nil,
        currency: String = "INR",
        category: String = "food",
        merchant: String = "Cafe",
        date: Date,
        avoidable: Bool = false
    ) -> Expense {
        Expense(
            id: id,
            userId: "u1",
            note: merchant,
            merchant: merchant,
            category: category,
            amount: amount,
            amountHome: amountHome,
            currency: currency,
            date: date,
            month: MonthKeyFormatter.monthKey(for: date),
            type: .expense,
            isAvoidable: avoidable
        )
    }

    @Test
    func merchantAndAvoidableTotalsUseOnlyResolvedHomeAmounts() {
        let date = Date(timeIntervalSince1970: 1_772_323_200)
        let converted = entry(
            "converted", amount: 5_000, amountHome: 60, date: date, avoidable: true
        )
        let missing = entry(
            "missing", amount: 3_000, date: date, avoidable: true
        )
        let home = entry(
            "home", amount: 40, currency: "USD", category: "transport",
            merchant: "Metro", date: date
        )

        let merchants = MerchantIntelligenceCalculator.calculate(
            currentExpenses: [converted, missing, home],
            previousExpenses: [],
            homeCurrency: "USD"
        )
        #expect(merchants.first { $0.merchant == "Cafe" }?.totalSpent == 60)
        #expect(merchants.first { $0.merchant == "Cafe" }?.transactionCount == 1)

        let avoidable = AvoidableSpendCalculator.calculate(
            currentExpenses: [converted, missing, home],
            previousExpenses: [],
            homeCurrency: "USD"
        )
        #expect(avoidable?.totalAvoidable == 60)
        #expect(avoidable?.totalSpending == 100)
    }

    @Test
    func heatmapKeepsUnconvertedMoneyInItsOriginalCurrencyBucket() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 3, day: 12))!
        let data = SpendingHeatmapCalculator.calculate(
            expenses: [
                entry("converted", amount: 5_000, amountHome: 60, date: date),
                entry("missing", amount: 3_000, date: date)
            ],
            month: "2026-03",
            homeCurrency: "USD",
            calendar: calendar
        )
        let key = DayKeyFormatter.dayKey(for: date, calendar: calendar)

        #expect(data?.monthTotal == 60)
        #expect(data?.currencyCode == "USD")
        #expect(data?.unconvertedTotalsByCurrency == ["INR": 3_000])
        #expect(data?.days[key]?.total == 60)
        #expect(data?.days[key]?.unconvertedTotalsByCurrency == ["INR": 3_000])
    }
}
