import Foundation
import Testing
@testable import SpendWiseNativeCore

struct NaturalLanguageExpenseSearchTests {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.firstWeekday = 1
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func expense(
        id: String = UUID().uuidString,
        note: String,
        merchant: String? = nil,
        category: String,
        categoryId: String? = nil,
        amount: Decimal,
        date: Date,
        type: EntryType = .expense
    ) -> Expense {
        Expense(
            id: id,
            userId: "u1",
            note: note,
            merchant: merchant,
            category: category,
            categoryId: categoryId,
            amount: amount,
            currency: "USD",
            date: date,
            month: MonthKeyFormatter.monthKey(for: date, calendar: calendar),
            type: type
        ).withResolvedMerchantIdentity()
    }

    @Test
    func matchesCategoryAndLastWeek() {
        let referenceDate = makeDate(2026, 3, 15)
        let search = NaturalLanguageExpenseSearch.parse(
            "food last week",
            calendar: calendar,
            referenceDate: referenceDate
        )

        let matching = expense(
            note: "Lunch",
            category: "food",
            amount: 12,
            date: makeDate(2026, 3, 10)
        )
        let tooRecent = expense(
            note: "Lunch",
            category: "food",
            amount: 12,
            date: makeDate(2026, 3, 15)
        )
        let wrongCategory = expense(
            note: "Uber",
            category: "transport",
            amount: 12,
            date: makeDate(2026, 3, 10)
        )

        #expect(NaturalLanguageExpenseSearch.matches(matching, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(tooRecent, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(wrongCategory, parsed: search, calendar: calendar))
    }

    @Test
    func matchesMerchantOverAmount() {
        let search = NaturalLanguageExpenseSearch.parse(
            "starbucks over 10",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )

        let matching = expense(
            note: "Coffee",
            merchant: "Starbucks",
            category: "food",
            amount: Decimal(string: "12.50")!,
            date: makeDate(2026, 3, 12)
        )
        let tooSmall = expense(
            note: "Coffee",
            merchant: "Starbucks",
            category: "food",
            amount: Decimal(string: "8.00")!,
            date: makeDate(2026, 3, 12)
        )

        #expect(NaturalLanguageExpenseSearch.matches(matching, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(tooSmall, parsed: search, calendar: calendar))
    }

    @Test
    func matchesSplitWithFriendPhraseAsFriendContext() {
        let search = NaturalLanguageExpenseSearch.parse(
            "split with neil",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )

        let matching = expense(
            note: "Dinner with Neil",
            category: "food",
            amount: 48,
            date: makeDate(2026, 3, 12)
        )
        let wrongFriend = expense(
            note: "Dinner with Ayush",
            category: "food",
            amount: 48,
            date: makeDate(2026, 3, 12)
        )

        #expect(NaturalLanguageExpenseSearch.matches(matching, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(wrongFriend, parsed: search, calendar: calendar))
    }

    @Test
    func matchesRentInMonth() {
        let search = NaturalLanguageExpenseSearch.parse(
            "rent in march",
            calendar: calendar,
            referenceDate: makeDate(2026, 6, 13)
        )

        let matching = expense(
            note: "Apartment rent",
            category: "rent",
            amount: 1200,
            date: makeDate(2026, 3, 1)
        )
        let wrongMonth = expense(
            note: "Apartment rent",
            category: "rent",
            amount: 1200,
            date: makeDate(2026, 2, 1)
        )

        #expect(NaturalLanguageExpenseSearch.matches(matching, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(wrongMonth, parsed: search, calendar: calendar))
    }

    @Test
    func matchesSubscriptionUnderAmount() {
        let search = NaturalLanguageExpenseSearch.parse(
            "subscriptions under 20",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )

        let matching = expense(
            note: "iCloud",
            category: "subscription",
            amount: Decimal(string: "9.99")!,
            date: makeDate(2026, 3, 12)
        )
        let tooLarge = expense(
            note: "Software subscription",
            category: "subscription",
            amount: Decimal(string: "29.99")!,
            date: makeDate(2026, 3, 12)
        )

        #expect(NaturalLanguageExpenseSearch.matches(matching, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(tooLarge, parsed: search, calendar: calendar))
    }

    @Test
    func matchesExpenseTypeAndYesterday() {
        let referenceDate = makeDate(2026, 3, 15)
        let search = NaturalLanguageExpenseSearch.parse(
            "expenses yesterday",
            calendar: calendar,
            referenceDate: referenceDate
        )

        let matching = expense(
            note: "Lunch",
            category: "food",
            amount: 12,
            date: makeDate(2026, 3, 14),
            type: .expense
        )
        let income = expense(
            note: "Paycheck",
            category: "salary",
            amount: 1200,
            date: makeDate(2026, 3, 14),
            type: .income
        )

        #expect(NaturalLanguageExpenseSearch.matches(matching, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(income, parsed: search, calendar: calendar))
    }

    @Test
    func merchantGroupSearchFindsCoffeeMerchants() {
        let search = NaturalLanguageExpenseSearch.parse(
            "coffee",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )

        let starbucks = expense(
            note: "Latte",
            merchant: "Starbucks",
            category: "food",
            amount: 6,
            date: makeDate(2026, 3, 12)
        )
        let dunkin = expense(
            note: "Breakfast",
            merchant: "Dunkin",
            category: "food",
            amount: 8,
            date: makeDate(2026, 3, 12)
        )
        let campusCafe = expense(
            note: "Lunch at campus cafe",
            merchant: "Campus Cafe",
            category: "food",
            amount: 12,
            date: makeDate(2026, 3, 12)
        )
        let blueBottle = expense(
            note: "Coffee",
            merchant: "Blue Bottle",
            category: "food",
            amount: 7,
            date: makeDate(2026, 3, 12)
        )
        let unrelated = expense(
            note: "Uber ride",
            merchant: "Uber",
            category: "transport",
            amount: 14,
            date: makeDate(2026, 3, 12)
        )

        #expect(NaturalLanguageExpenseSearch.matches(starbucks, parsed: search, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(dunkin, parsed: search, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(campusCafe, parsed: search, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(blueBottle, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(unrelated, parsed: search, calendar: calendar))
    }

    @Test
    func merchantGroupSearchCombinesWithAmountFilters() {
        let search = NaturalLanguageExpenseSearch.parse(
            "coffee over 7",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )

        let matching = expense(
            note: "Breakfast",
            merchant: "Dunkin",
            category: "food",
            amount: 8,
            date: makeDate(2026, 3, 12)
        )
        let tooSmall = expense(
            note: "Latte",
            merchant: "Starbucks",
            category: "food",
            amount: 6,
            date: makeDate(2026, 3, 12)
        )

        #expect(NaturalLanguageExpenseSearch.matches(matching, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(tooSmall, parsed: search, calendar: calendar))
    }

    @Test
    func matchesThisWeekend() {
        let search = NaturalLanguageExpenseSearch.parse(
            "this weekend",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 11)
        )

        let saturday = expense(note: "Coffee", category: "food", amount: 6, date: makeDate(2026, 3, 14))
        let sunday = expense(note: "Groceries", category: "food", amount: 40, date: makeDate(2026, 3, 15))
        let friday = expense(note: "Friday dinner", category: "food", amount: 20, date: makeDate(2026, 3, 13))
        let monday = expense(note: "Monday lunch", category: "food", amount: 12, date: makeDate(2026, 3, 16))

        #expect(NaturalLanguageExpenseSearch.matches(saturday, parsed: search, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(sunday, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(friday, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(monday, parsed: search, calendar: calendar))
    }

    @Test
    func matchesLastWeekend() {
        let search = NaturalLanguageExpenseSearch.parse(
            "last weekend",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 11)
        )

        let saturday = expense(note: "Coffee", category: "food", amount: 6, date: makeDate(2026, 3, 7))
        let sunday = expense(note: "Groceries", category: "food", amount: 40, date: makeDate(2026, 3, 8))
        let nextSaturday = expense(note: "Coffee", category: "food", amount: 6, date: makeDate(2026, 3, 14))

        #expect(NaturalLanguageExpenseSearch.matches(saturday, parsed: search, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(sunday, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(nextSaturday, parsed: search, calendar: calendar))
    }

    @Test
    func matchesPastSevenDays() {
        let search = NaturalLanguageExpenseSearch.parse(
            "past 7 days",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )

        let firstIncluded = expense(note: "Lunch", category: "food", amount: 12, date: makeDate(2026, 3, 9))
        let today = expense(note: "Coffee", category: "food", amount: 6, date: makeDate(2026, 3, 15))
        let tooOld = expense(note: "Dinner", category: "food", amount: 22, date: makeDate(2026, 3, 8))

        #expect(NaturalLanguageExpenseSearch.matches(firstIncluded, parsed: search, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(today, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(tooOld, parsed: search, calendar: calendar))
    }

    @Test
    func matchesExplicitMonthAndYear() {
        let search = NaturalLanguageExpenseSearch.parse(
            "march 2026",
            calendar: calendar,
            referenceDate: makeDate(2026, 6, 13)
        )

        let matching = expense(note: "Rent", category: "rent", amount: 1200, date: makeDate(2026, 3, 1))
        let wrongYear = expense(note: "Rent", category: "rent", amount: 1200, date: makeDate(2025, 3, 1))
        let wrongMonth = expense(note: "Rent", category: "rent", amount: 1200, date: makeDate(2026, 4, 1))

        #expect(NaturalLanguageExpenseSearch.matches(matching, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(wrongYear, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(wrongMonth, parsed: search, calendar: calendar))
    }

    @Test
    func matchesQuarterSearch() {
        let search = NaturalLanguageExpenseSearch.parse(
            "q1",
            calendar: calendar,
            referenceDate: makeDate(2026, 6, 13)
        )

        let january = expense(note: "Books", category: "education", amount: 80, date: makeDate(2026, 1, 20))
        let march = expense(note: "Rent", category: "rent", amount: 1200, date: makeDate(2026, 3, 31))
        let april = expense(note: "Rent", category: "rent", amount: 1200, date: makeDate(2026, 4, 1))

        #expect(NaturalLanguageExpenseSearch.matches(january, parsed: search, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(march, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(april, parsed: search, calendar: calendar))
    }

    @Test
    func matchesSeasonSearch() {
        let search = NaturalLanguageExpenseSearch.parse(
            "summer",
            calendar: calendar,
            referenceDate: makeDate(2026, 6, 13)
        )

        let june = expense(note: "Trip", category: "transport", amount: 200, date: makeDate(2026, 6, 1))
        let august = expense(note: "Trip", category: "transport", amount: 200, date: makeDate(2026, 8, 31))
        let september = expense(note: "Trip", category: "transport", amount: 200, date: makeDate(2026, 9, 1))

        #expect(NaturalLanguageExpenseSearch.matches(june, parsed: search, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(august, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(september, parsed: search, calendar: calendar))
    }

    @Test
    func matchesBeforeMonth() {
        let search = NaturalLanguageExpenseSearch.parse(
            "before march",
            calendar: calendar,
            referenceDate: makeDate(2026, 6, 13)
        )

        let february = expense(note: "Coffee", category: "food", amount: 6, date: makeDate(2026, 2, 28))
        let marchFirst = expense(note: "Coffee", category: "food", amount: 6, date: makeDate(2026, 3, 1))

        #expect(NaturalLanguageExpenseSearch.matches(february, parsed: search, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(marchFirst, parsed: search, calendar: calendar))
    }

    @Test
    func matchesAfterMonthDay() {
        let search = NaturalLanguageExpenseSearch.parse(
            "after jan 10",
            calendar: calendar,
            referenceDate: makeDate(2026, 6, 13)
        )

        let janTen = expense(note: "Coffee", category: "food", amount: 6, date: makeDate(2026, 1, 10))
        let janEleven = expense(note: "Coffee", category: "food", amount: 6, date: makeDate(2026, 1, 11))
        let february = expense(note: "Coffee", category: "food", amount: 6, date: makeDate(2026, 2, 1))

        #expect(!NaturalLanguageExpenseSearch.matches(janTen, parsed: search, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(janEleven, parsed: search, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(february, parsed: search, calendar: calendar))
    }

    @Test
    func typoTolerantCategorySearchFindsMisspelledCategories() {
        let subscriptionSearch = NaturalLanguageExpenseSearch.parse(
            "subscrption under 20",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )
        let transportSearch = NaturalLanguageExpenseSearch.parse(
            "transprt",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )
        let grocerySearch = NaturalLanguageExpenseSearch.parse(
            "grocerry",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )

        let subscription = expense(
            note: "iCloud",
            category: "subscription",
            amount: Decimal(string: "9.99")!,
            date: makeDate(2026, 3, 12)
        )
        let transport = expense(
            note: "Uber ride",
            merchant: "Uber",
            category: "transport",
            amount: 14,
            date: makeDate(2026, 3, 12)
        )
        let groceries = expense(
            note: "Grocery run",
            merchant: "Trader Joe's",
            category: "food",
            amount: 42,
            date: makeDate(2026, 3, 12)
        )
        let unrelated = expense(
            note: "Movie",
            category: "entertainment",
            amount: 18,
            date: makeDate(2026, 3, 12)
        )

        #expect(NaturalLanguageExpenseSearch.matches(subscription, parsed: subscriptionSearch, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(unrelated, parsed: subscriptionSearch, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(transport, parsed: transportSearch, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(unrelated, parsed: transportSearch, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(groceries, parsed: grocerySearch, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(unrelated, parsed: grocerySearch, calendar: calendar))
    }

    @Test
    func fuzzyMerchantSearchFindsCanonicalMerchants() {
        let starbucksSearch = NaturalLanguageExpenseSearch.parse(
            "starbuks",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )
        let mcdSearch = NaturalLanguageExpenseSearch.parse(
            "mcd",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )
        let zomatoSearch = NaturalLanguageExpenseSearch.parse(
            "zomto",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )
        let swiggySearch = NaturalLanguageExpenseSearch.parse(
            "swigy",
            calendar: calendar,
            referenceDate: makeDate(2026, 3, 15)
        )

        let starbucks = expense(
            note: "Coffee",
            merchant: "Starbucks",
            category: "food",
            amount: 6,
            date: makeDate(2026, 3, 12)
        )
        let mcdonalds = expense(
            note: "Burger",
            merchant: "McDonald's",
            category: "food",
            amount: 11,
            date: makeDate(2026, 3, 12)
        )
        let zomato = expense(
            note: "Dinner delivery",
            merchant: "Zomato",
            category: "food",
            amount: 18,
            date: makeDate(2026, 3, 12)
        )
        let swiggy = expense(
            note: "Lunch delivery",
            merchant: "Swiggy",
            category: "food",
            amount: 15,
            date: makeDate(2026, 3, 12)
        )
        let unrelated = expense(
            note: "Uber ride",
            merchant: "Uber",
            category: "transport",
            amount: 14,
            date: makeDate(2026, 3, 12)
        )

        #expect(NaturalLanguageExpenseSearch.matches(starbucks, parsed: starbucksSearch, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(unrelated, parsed: starbucksSearch, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(mcdonalds, parsed: mcdSearch, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(unrelated, parsed: mcdSearch, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(zomato, parsed: zomatoSearch, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(unrelated, parsed: zomatoSearch, calendar: calendar))
        #expect(NaturalLanguageExpenseSearch.matches(swiggy, parsed: swiggySearch, calendar: calendar))
        #expect(!NaturalLanguageExpenseSearch.matches(unrelated, parsed: swiggySearch, calendar: calendar))
    }
}
