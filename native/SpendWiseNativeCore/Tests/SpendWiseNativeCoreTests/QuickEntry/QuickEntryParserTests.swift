import Foundation
import Testing
@testable import SpendWiseNativeCore

struct QuickEntryParserTests {
    // Fixed reference: a Wednesday at noon UTC.
    private static let wednesday: Date = {
        var components = DateComponents()
        components.year = 2026; components.month = 6; components.day = 10
        components.hour = 12
        components.timeZone = TimeZone(identifier: "UTC")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: components)!
    }()

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func parse(_ input: String) -> ParsedQuickEntry? {
        QuickEntryParser.parse(input, now: Self.wednesday, calendar: Self.utcCalendar)
    }

    private func daysBetween(_ from: Date, _ to: Date) -> Int {
        Self.utcCalendar.dateComponents([.day], from: from, to: to).day ?? .min
    }

    @Test
    func parsesMerchantAmountAndYesterday() {
        let parsed = parse("starbucks 6.50 yesterday")
        #expect(parsed?.amount == Decimal(string: "6.50"))
        #expect(parsed?.merchant == "starbucks")
        #expect(daysBetween(parsed!.date!, Self.wednesday) == 1)
    }

    @Test
    func orderDoesNotMatter() {
        let parsed = parse("yesterday 6.50 starbucks")
        #expect(parsed?.amount == Decimal(string: "6.50"))
        #expect(parsed?.merchant == "starbucks")
        #expect(parsed?.date != nil)
    }

    @Test
    func currencySymbolsAndCommasAreStripped() {
        #expect(parse("$12 uber")?.amount == 12)
        #expect(parse("₹1,200 rent")?.amount == 1200)
        #expect(parse("₹1,200 rent")?.merchant == "rent")
    }

    @Test
    func amountOnlyAndNoDateDefaultsToNilDate() {
        let parsed = parse("chai 20")
        #expect(parsed?.amount == 20)
        #expect(parsed?.merchant == "chai")
        #expect(parsed?.date == nil)
    }

    @Test
    func merchantOnlyPhraseIsNotAQuickAdd() {
        #expect(parse("starbucks") == nil)
        #expect(parse("two words") == nil)
        #expect(parse("") == nil)
    }

    @Test
    func multiWordMerchantsSurviveParsing() {
        let parsed = parse("blue tokai coffee 350 yesterday")
        #expect(parsed?.merchant == "blue tokai coffee")
        #expect(parsed?.amount == 350)
    }

    @Test
    func weekdayResolvesToMostRecentPastOccurrence() {
        // Reference day is Wednesday; "monday" → 2 days ago.
        let parsed = parse("gym 500 monday")
        #expect(daysBetween(parsed!.date!, Self.wednesday) == 2)
    }

    @Test
    func sameWeekdayMeansTodayUnlessLast() {
        // "wednesday" on a Wednesday → today.
        let today = parse("lunch 12 wednesday")
        #expect(daysBetween(today!.date!, Self.wednesday) == 0)

        // "last wednesday" → a week ago, and "last" is consumed from merchant.
        let lastWeek = parse("lunch 12 last wednesday")
        #expect(daysBetween(lastWeek!.date!, Self.wednesday) == 7)
        #expect(lastWeek?.merchant == "lunch")
    }

    @Test
    func decimalsBeyondTwoPlacesAreNotMoney() {
        // Looks like an ID/reference, not an amount.
        #expect(QuickEntryParser.moneyValue(from: "6.505") == nil)
        #expect(QuickEntryParser.moneyValue(from: "abc") == nil)
        #expect(QuickEntryParser.moneyValue(from: "12.5") == Decimal(string: "12.5"))
    }

    @Test
    func todayKeywordSetsDateAndLeavesMerchantClean() {
        let parsed = parse("qdoba 11.25 today")
        #expect(parsed?.merchant == "qdoba")
        #expect(daysBetween(parsed!.date!, Self.wednesday) == 0)
    }

    // MARK: Explicit dates ("june 5")

    private func monthDay(_ date: Date?) -> (Int, Int, Int)? {
        guard let date else { return nil }
        let c = Self.utcCalendar.dateComponents([.year, .month, .day], from: date)
        return (c.year!, c.month!, c.day!)
    }

    @Test
    func parsesMonthDayDates() {
        // Reference "now" is June 10, 2026.
        let parsed = parse("starbucks 6.50 june 5")
        #expect(parsed?.merchant == "starbucks")
        #expect(parsed?.amount == Decimal(string: "6.50"))
        #expect(monthDay(parsed?.date)! == (2026, 6, 5))
    }

    @Test
    func parsesDayBeforeMonthAndCapitalization() {
        let parsed = parse("5 June lunch 200")
        #expect(parsed?.merchant == "lunch")
        #expect(parsed?.amount == 200)
        #expect(monthDay(parsed?.date)! == (2026, 6, 5))
    }

    @Test
    func futureMonthDayRollsBackAYear() {
        // July 4 hasn't happened yet on June 10, 2026 → July 4, 2025.
        let parsed = parse("rent 1200 on july 4")
        #expect(parsed?.merchant == "rent")
        #expect(monthDay(parsed?.date)! == (2025, 7, 4))
    }

    @Test
    func bareOrdinalResolvesWithinRecentPast() {
        // "5th" → June 5 (already passed this month).
        let fifth = parse("coffee 80 on the 5th")
        #expect(fifth?.merchant == "coffee")
        #expect(monthDay(fifth?.date)! == (2026, 6, 5))

        // "15th" is still ahead → May 15.
        let fifteenth = parse("gym 500 15th")
        #expect(fifteenth?.merchant == "gym")
        #expect(monthDay(fifteenth?.date)! == (2026, 5, 15))
    }

    @Test
    func bareNumbersAreNeverDatesWithoutContext() {
        // "5" with no month and no ordinal suffix is an amount.
        let parsed = parse("chai 5")
        #expect(parsed?.amount == 5)
        #expect(parsed?.date == nil)
    }

    @Test
    func shortMonthNamesWork() {
        let parsed = parse("flight 4500 jun 1")
        #expect(monthDay(parsed?.date)! == (2026, 6, 1))
    }
    // MARK: - Hinglish / Gujarati

    @Test
    func hinglishRecurrenceWordSetsWeekly() {
        // The exact phrase users type: "iphone hafta" = iPhone, weekly.
        let parsed = parse("iphone hafta")
        #expect(parsed != nil)
        #expect(parsed?.merchant == "iphone")
        #expect(parsed?.recurrence == "weekly")
        #expect(parsed?.amount == nil)
    }

    @Test
    func appleHaftaKeepsAppleAsMerchantAndWeeklyCadence() {
        let parsed = parse("apple hafta")
        #expect(parsed != nil)
        #expect(parsed?.merchant == "apple")
        #expect(parsed?.recurrence == "weekly")
        #expect(parsed?.amount == nil)
    }

    @Test
    func hinglishRecurrenceWithAmountAndHar() {
        let parsed = parse("iphone 1500 har hafte")
        #expect(parsed?.merchant == "iphone")
        #expect(parsed?.amount == 1500)
        #expect(parsed?.recurrence == "weekly")
    }

    @Test
    func hindiRelativeDaysResolveToThePast() {
        // kal = yesterday (past reading for an expense tracker)
        let kal = parse("chai 20 kal")
        #expect(kal?.merchant == "chai")
        #expect(kal?.amount == 20)
        #expect(daysBetween(kal!.date!, Self.wednesday) == 1)

        // parso = day before yesterday
        let parso = parse("kirana 500 parso")
        #expect(parso?.merchant == "kirana")
        #expect(daysBetween(parso!.date!, Self.wednesday) == 2)

        // aaj = today
        let aaj = parse("coffee 100 aaj")
        #expect(daysBetween(aaj!.date!, Self.wednesday) == 0)
    }

    @Test
    func gujaratiWordsWork() {
        // aje = today (Gujarati)
        let aje = parse("nasto 50 aje")
        #expect(aje?.merchant == "nasto")
        #expect(daysBetween(aje!.date!, Self.wednesday) == 0)

        // athvadiyu = week -> weekly cadence
        let weekly = parse("tiffin 800 athvadiyu")
        #expect(weekly?.recurrence == "weekly")

        // mahine = monthly
        let monthly = parse("bhada 8000 mahine")
        #expect(monthly?.merchant == "bhada")
        #expect(monthly?.recurrence == "monthly")
    }

    @Test
    func indianMultiWordFoodPhraseSurvivesParsing() {
        let parsed = parse("ganne ka juice 40 kal")
        #expect(parsed?.merchant == "ganne ka juice")
        #expect(parsed?.amount == 40)
        #expect(daysBetween(parsed!.date!, Self.wednesday) == 1)
    }

    @Test
    func dailyAndYearlyCadences() {
        #expect(parse("gym roj")?.recurrence == "daily")
        #expect(parse("insurance 5000 salana")?.recurrence == "yearly")
    }

    @Test
    func recurrenceWordsDoNotPolluteMerchant() {
        let parsed = parse("netflix har mahine 199")
        #expect(parsed?.merchant == "netflix")
        #expect(parsed?.recurrence == "monthly")
        #expect(parsed?.amount == 199)
    }
}
