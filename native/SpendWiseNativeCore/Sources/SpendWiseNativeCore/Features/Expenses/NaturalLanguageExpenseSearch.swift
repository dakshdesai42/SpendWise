import Foundation

public struct ParsedExpenseSearch: Equatable, Sendable {
    public var rawQuery: String
    public var terms: [String]
    public var categoryKeys: Set<String>
    public var dateRange: DateInterval?
    public var minimumAmount: Decimal?
    public var minimumIsExclusive: Bool
    public var maximumAmount: Decimal?
    public var maximumIsExclusive: Bool
    public var type: EntryType?
    public var splitFriendTerms: [String]
    public var merchantGroupTerms: [String]

    public var isEmpty: Bool {
        terms.isEmpty
        && categoryKeys.isEmpty
        && dateRange == nil
        && minimumAmount == nil
        && maximumAmount == nil
        && type == nil
        && splitFriendTerms.isEmpty
        && merchantGroupTerms.isEmpty
    }
}

public enum NaturalLanguageExpenseSearch {
    private static let extraCategoryAliases: [String: String] = [
        "grocery": "system_food",
        "grocerry": "system_food",
        "transportation": "system_transport",
        "transit": "system_transport",
        "commute": "system_transport",
        "subs": "system_subscription",
        "sub": "system_subscription",
        "subscribe": "system_subscription",
        "utility": "system_utilities",
        "bill": "system_utilities"
    ]

    private static let merchantGroups: [String: [String]] = [
        "coffee": [
            "coffee", "cafe", "café", "espresso", "latte", "mocha", "cold brew",
            "starbucks", "dunkin", "dunkin donuts", "blue bottle", "bluebottle",
            "blue tokai", "third wave coffee", "third wave", "cafe coffee day",
            "coffee day", "ccd", "peet", "peets", "dutch bros", "tim hortons",
            "caribou coffee", "philz", "lavazza", "pret", "costa coffee",
            "nero", "caffe nero", "greggs", "chaayos", "chai point",
            "chaipoint", "campus cafe", "campus café"
        ],
        "tea": [
            "tea", "chai", "matcha", "boba", "bubble tea", "milk tea",
            "gong cha", "kung fu tea", "sharetea", "boba guys", "chaayos",
            "chai point", "chaipoint", "starbucks", "dunkin"
        ],
        "fastfood": [
            "fast food", "burger", "fries", "mcd", "mcdonald", "mcdonalds",
            "burger king", "kfc", "wendy", "taco bell", "subway", "chipotle",
            "five guys", "shake shack", "popeyes", "chick fil a",
            "in n out", "sonic", "whataburger"
        ],
        "groceries": [
            "grocery", "groceries", "supermarket", "market", "whole foods",
            "trader joe", "kroger", "safeway", "aldi", "publix", "instacart",
            "bigbasket", "blinkit", "zepto", "dmart", "jiomart", "patel brothers",
            "h mart", "99 ranch"
        ]
    ]

    public static func parse(
        _ query: String,
        calendar: Calendar = .current,
        referenceDate: Date = Date()
    ) -> ParsedExpenseSearch {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ParsedExpenseSearch(
                rawQuery: "",
                terms: [],
                categoryKeys: [],
                dateRange: nil,
                minimumAmount: nil,
                minimumIsExclusive: false,
                maximumAmount: nil,
                maximumIsExclusive: false,
                type: nil,
                splitFriendTerms: [],
                merchantGroupTerms: []
            )
        }

        let tokens = tokenize(trimmed)
        var consumed = Set<Int>()
        var categoryKeys = Set<String>()
        var dateRange: DateInterval?
        var minimumAmount: Decimal?
        var minimumIsExclusive = false
        var maximumAmount: Decimal?
        var maximumIsExclusive = false
        var type: EntryType?
        var splitFriendTerms: [String] = []
        var merchantGroupTerms: [String] = []
        var hasSplitIntent = false

        parseDate(
            tokens: tokens,
            consumed: &consumed,
            dateRange: &dateRange,
            calendar: calendar,
            referenceDate: referenceDate
        )
        parseAmount(
            tokens: tokens,
            consumed: &consumed,
            minimumAmount: &minimumAmount,
            minimumIsExclusive: &minimumIsExclusive,
            maximumAmount: &maximumAmount,
            maximumIsExclusive: &maximumIsExclusive
        )

        for index in tokens.indices where !consumed.contains(index) {
            let token = tokens[index]
            if let groupTerms = merchantGroupSearchTerms(for: token) {
                merchantGroupTerms.append(contentsOf: groupTerms)
                consumed.insert(index)
                continue
            }

            if let keys = categorySearchKeys(for: token) {
                categoryKeys.formUnion(keys)
                consumed.insert(index)
                continue
            }

            switch token {
            case "expense", "expenses", "spending", "spent":
                type = .expense
                consumed.insert(index)
            case "income", "incomes", "paycheck", "salary":
                type = .income
                consumed.insert(index)
            case "split", "splits", "shared", "share":
                hasSplitIntent = true
                consumed.insert(index)
            case "with":
                consumed.insert(index)
            default:
                break
            }
        }

        let ignoredTerms: Set<String> = ["in", "on", "at", "for", "from", "to", "the", "a", "an", "and", "of"]
        let remainingTerms = tokens.indices.compactMap { index -> String? in
            guard !consumed.contains(index) else { return nil }
            let token = tokens[index]
            guard !ignoredTerms.contains(token) else { return nil }
            return token
        }

        if hasSplitIntent {
            splitFriendTerms = remainingTerms
        }

        return ParsedExpenseSearch(
            rawQuery: trimmed,
            terms: remainingTerms,
            categoryKeys: categoryKeys,
            dateRange: dateRange,
            minimumAmount: minimumAmount,
            minimumIsExclusive: minimumIsExclusive,
            maximumAmount: maximumAmount,
            maximumIsExclusive: maximumIsExclusive,
            type: type,
            splitFriendTerms: splitFriendTerms,
            merchantGroupTerms: deduped(merchantGroupTerms)
        )
    }

    public static func matches(
        _ expense: Expense,
        parsed search: ParsedExpenseSearch,
        calendar: Calendar = .current
    ) -> Bool {
        guard !search.isEmpty else { return true }

        if let type = search.type, expense.type != type {
            return false
        }

        if let minimum = search.minimumAmount {
            if search.minimumIsExclusive {
                guard expense.amount > minimum else { return false }
            } else {
                guard expense.amount >= minimum else { return false }
            }
        }

        if let maximum = search.maximumAmount {
            if search.maximumIsExclusive {
                guard expense.amount < maximum else { return false }
            } else {
                guard expense.amount <= maximum else { return false }
            }
        }

        if let dateRange = search.dateRange,
           !dateRangeContains(dateRange, expense.date) {
            return false
        }

        if !search.categoryKeys.isEmpty,
           search.categoryKeys.isDisjoint(with: expenseCategoryKeys(for: expense)) {
            return false
        }

        let haystack = searchableText(for: expense, calendar: calendar)
        if !search.terms.allSatisfy({ searchTermMatches($0, haystack: haystack, expense: expense) }) {
            return false
        }

        if !search.merchantGroupTerms.isEmpty,
           !search.merchantGroupTerms.contains(where: { haystack.contains($0) }) {
            return false
        }

        if !search.splitFriendTerms.isEmpty,
           !search.splitFriendTerms.allSatisfy({ haystack.contains($0) }) {
            return false
        }

        return true
    }

    // MARK: - Date Parsing

    private static func parseDate(
        tokens: [String],
        consumed: inout Set<Int>,
        dateRange: inout DateInterval?,
        calendar: Calendar,
        referenceDate: Date
    ) {
        for index in tokens.indices {
            guard !consumed.contains(index) else { continue }
            let token = tokens[index]
            switch token {
            case "before":
                if let boundary = dateBoundary(tokens: tokens, start: index + 1, calendar: calendar, referenceDate: referenceDate) {
                    dateRange = DateInterval(start: .distantPast, end: boundary.range.start)
                    consumed.insert(index)
                    consumed.formUnion(boundary.consumed)
                }
            case "after":
                if let boundary = dateBoundary(tokens: tokens, start: index + 1, calendar: calendar, referenceDate: referenceDate) {
                    dateRange = DateInterval(start: boundary.range.end, end: .distantFuture)
                    consumed.insert(index)
                    consumed.formUnion(boundary.consumed)
                }
            case "today":
                dateRange = dayRange(for: referenceDate, calendar: calendar)
                consumed.insert(index)
            case "yesterday":
                if let date = calendar.date(byAdding: .day, value: -1, to: referenceDate) {
                    dateRange = dayRange(for: date, calendar: calendar)
                    consumed.insert(index)
                }
            case "week" where previousToken(tokens, index) == "last":
                dateRange = relativeWeekRange(offset: -1, calendar: calendar, referenceDate: referenceDate)
                consumed.insert(index)
                consumed.insert(index - 1)
            case "week" where previousToken(tokens, index) == "this":
                dateRange = relativeWeekRange(offset: 0, calendar: calendar, referenceDate: referenceDate)
                consumed.insert(index)
                consumed.insert(index - 1)
            case "month" where previousToken(tokens, index) == "last":
                dateRange = relativeMonthRange(offset: -1, calendar: calendar, referenceDate: referenceDate)
                consumed.insert(index)
                consumed.insert(index - 1)
            case "month" where previousToken(tokens, index) == "this":
                dateRange = relativeMonthRange(offset: 0, calendar: calendar, referenceDate: referenceDate)
                consumed.insert(index)
                consumed.insert(index - 1)
            case "weekend" where previousToken(tokens, index) == "this":
                dateRange = weekendRange(offset: 0, calendar: calendar, referenceDate: referenceDate)
                consumed.insert(index)
                consumed.insert(index - 1)
            case "weekend" where previousToken(tokens, index) == "last":
                dateRange = weekendRange(offset: -1, calendar: calendar, referenceDate: referenceDate)
                consumed.insert(index)
                consumed.insert(index - 1)
            case "days" where previousToken(tokens, index) != nil
                && ["last", "past"].contains(previousToken(tokens, index - 1) ?? ""):
                if let countToken = previousToken(tokens, index),
                   let count = Int(countToken),
                   let start = calendar.date(
                    byAdding: .day,
                    value: -(max(count, 1) - 1),
                    to: calendar.startOfDay(for: referenceDate)
                   ),
                   let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: referenceDate)) {
                    dateRange = DateInterval(start: start, end: end)
                    consumed.insert(index)
                    consumed.insert(index - 1)
                    consumed.insert(index - 2)
                }
            default:
                if let quarter = quarterNumber(for: token) {
                    let year = yearNear(tokens: tokens, index: index) ?? calendar.component(.year, from: referenceDate)
                    if let range = quarterRange(quarter: quarter, year: year, calendar: calendar) {
                        dateRange = range
                        consumed.insert(index)
                        if previousToken(tokens, index) == "in" {
                            consumed.insert(index - 1)
                        }
                        if let nextYear = nextToken(tokens, index).flatMap(Int.init), nextYear >= 1900 {
                            consumed.insert(index + 1)
                        }
                    }
                } else if let season = seasonRange(for: token, year: yearNear(tokens: tokens, index: index) ?? calendar.component(.year, from: referenceDate), calendar: calendar) {
                    dateRange = season
                    consumed.insert(index)
                    if previousToken(tokens, index) == "in" {
                        consumed.insert(index - 1)
                    }
                    if let nextYear = nextToken(tokens, index).flatMap(Int.init), nextYear >= 1900 {
                        consumed.insert(index + 1)
                    }
                } else if let month = monthNumber(for: token) {
                    let referenceYear = calendar.component(.year, from: referenceDate)
                    let day = nextToken(tokens, index).flatMap(Int.init)
                    let yearAfterDay = nextToken(tokens, index + 1).flatMap(Int.init)
                    let explicitYear = yearAfterDay.flatMap { $0 >= 1900 ? $0 : nil }
                    let year = explicitYear
                        ?? yearNearMonth(tokens: tokens, monthIndex: index)
                        ?? referenceYear

                    if let day, (1...31).contains(day),
                       let range = monthDayRange(month: month, day: day, year: year, calendar: calendar) {
                        dateRange = range
                        consumed.insert(index)
                        consumed.insert(index + 1)
                        if let yearAfterDay, yearAfterDay >= 1900 {
                            consumed.insert(index + 2)
                        }
                    } else if let range = monthRange(month: month, year: year, calendar: calendar) {
                        dateRange = range
                        consumed.insert(index)
                        if previousToken(tokens, index) == "in" {
                            consumed.insert(index - 1)
                        }
                        if let nextYear = nextToken(tokens, index).flatMap(Int.init), nextYear >= 1900 {
                            consumed.insert(index + 1)
                        }
                    }
                }
            }
        }
    }

    private static func dayRange(for date: Date, calendar: Calendar) -> DateInterval? {
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private static func weekendRange(offset: Int, calendar: Calendar, referenceDate: Date) -> DateInterval? {
        let startOfDay = calendar.startOfDay(for: referenceDate)
        let weekday = calendar.component(.weekday, from: startOfDay)

        let thisSaturday: Date?
        if weekday == 7 {
            thisSaturday = startOfDay
        } else if weekday == 1 {
            thisSaturday = calendar.date(byAdding: .day, value: -1, to: startOfDay)
        } else {
            thisSaturday = calendar.date(byAdding: .day, value: 7 - weekday, to: startOfDay)
        }

        guard let baseSaturday = thisSaturday,
              let start = calendar.date(byAdding: .day, value: offset * 7, to: baseSaturday),
              let end = calendar.date(byAdding: .day, value: 2, to: start) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    private static func relativeWeekRange(offset: Int, calendar: Calendar, referenceDate: Date) -> DateInterval? {
        guard let currentWeek = calendar.dateInterval(of: .weekOfYear, for: referenceDate),
              let start = calendar.date(byAdding: .weekOfYear, value: offset, to: currentWeek.start),
              let end = calendar.date(byAdding: .weekOfYear, value: offset + 1, to: currentWeek.start) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    private static func relativeMonthRange(offset: Int, calendar: Calendar, referenceDate: Date) -> DateInterval? {
        guard let currentMonth = calendar.dateInterval(of: .month, for: referenceDate),
              let start = calendar.date(byAdding: .month, value: offset, to: currentMonth.start),
              let end = calendar.date(byAdding: .month, value: offset + 1, to: currentMonth.start) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    private static func monthRange(month: Int, year: Int, calendar: Calendar) -> DateInterval? {
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let end = calendar.date(byAdding: .month, value: 1, to: start) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    private static func monthDayRange(month: Int, day: Int, year: Int, calendar: Calendar) -> DateInterval? {
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              let end = calendar.date(byAdding: .day, value: 1, to: start) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    private static func quarterRange(quarter: Int, year: Int, calendar: Calendar) -> DateInterval? {
        let startMonth = ((quarter - 1) * 3) + 1
        guard let start = calendar.date(from: DateComponents(year: year, month: startMonth, day: 1)),
              let end = calendar.date(byAdding: .month, value: 3, to: start) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    private static func seasonRange(for token: String, year: Int, calendar: Calendar) -> DateInterval? {
        switch token {
        case "spring":
            return monthSpan(startMonth: 3, monthCount: 3, year: year, calendar: calendar)
        case "summer":
            return monthSpan(startMonth: 6, monthCount: 3, year: year, calendar: calendar)
        case "fall", "autumn":
            return monthSpan(startMonth: 9, monthCount: 3, year: year, calendar: calendar)
        case "winter":
            guard let start = calendar.date(from: DateComponents(year: year, month: 12, day: 1)),
                  let end = calendar.date(from: DateComponents(year: year + 1, month: 3, day: 1)) else {
                return nil
            }
            return DateInterval(start: start, end: end)
        default:
            return nil
        }
    }

    private static func monthSpan(startMonth: Int, monthCount: Int, year: Int, calendar: Calendar) -> DateInterval? {
        guard let start = calendar.date(from: DateComponents(year: year, month: startMonth, day: 1)),
              let end = calendar.date(byAdding: .month, value: monthCount, to: start) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    private static func dateBoundary(
        tokens: [String],
        start: Int,
        calendar: Calendar,
        referenceDate: Date
    ) -> (range: DateInterval, consumed: Set<Int>)? {
        guard start < tokens.count else { return nil }
        let token = tokens[start]
        let referenceYear = calendar.component(.year, from: referenceDate)

        if let quarter = quarterNumber(for: token),
           let range = quarterRange(quarter: quarter, year: yearNear(tokens: tokens, index: start) ?? referenceYear, calendar: calendar) {
            var consumed: Set<Int> = [start]
            if nextToken(tokens, start).flatMap(Int.init) != nil {
                consumed.insert(start + 1)
            }
            return (range, consumed)
        }

        if let range = seasonRange(
            for: token,
            year: yearNear(tokens: tokens, index: start) ?? referenceYear,
            calendar: calendar
        ) {
            var consumed: Set<Int> = [start]
            if nextToken(tokens, start).flatMap(Int.init) != nil {
                consumed.insert(start + 1)
            }
            return (range, consumed)
        }

        if let month = monthNumber(for: token) {
            var consumed: Set<Int> = [start]
            let inferredYear = yearNear(tokens: tokens, index: start) ?? referenceYear
            if let dayToken = nextToken(tokens, start),
               let day = Int(dayToken),
               (1...31).contains(day),
               let explicitYear = nextToken(tokens, start + 1).flatMap(Int.init),
               explicitYear >= 1900,
               let range = monthDayRange(month: month, day: day, year: explicitYear, calendar: calendar) {
                consumed.insert(start + 1)
                consumed.insert(start + 2)
                return (range, consumed)
            }
            if let dayToken = nextToken(tokens, start),
               let day = Int(dayToken),
               (1...31).contains(day),
               let range = monthDayRange(month: month, day: day, year: inferredYear, calendar: calendar) {
                consumed.insert(start + 1)
                return (range, consumed)
            }
            let year = yearNear(tokens: tokens, index: start) ?? referenceYear
            if let range = monthRange(month: month, year: year, calendar: calendar) {
                if let nextYear = nextToken(tokens, start).flatMap(Int.init), nextYear >= 1900 {
                    consumed.insert(start + 1)
                }
                return (range, consumed)
            }
        }

        if token == "today", let range = dayRange(for: referenceDate, calendar: calendar) {
            return (range, [start])
        }

        if token == "yesterday",
           let date = calendar.date(byAdding: .day, value: -1, to: referenceDate),
           let range = dayRange(for: date, calendar: calendar) {
            return (range, [start])
        }

        return nil
    }

    // MARK: - Amount Parsing

    private static func parseAmount(
        tokens: [String],
        consumed: inout Set<Int>,
        minimumAmount: inout Decimal?,
        minimumIsExclusive: inout Bool,
        maximumAmount: inout Decimal?,
        maximumIsExclusive: inout Bool
    ) {
        for index in tokens.indices {
            let token = tokens[index]

            if token == "between",
               let first = numberToken(tokens, from: index + 1),
               let second = numberToken(tokens, from: first.index + 1) {
                minimumAmount = first.value
                minimumIsExclusive = false
                maximumAmount = second.value
                maximumIsExclusive = false
                consumed.formUnion(index...second.index)
                continue
            }

            if ["over", "above"].contains(token),
               let amount = numberToken(tokens, from: index + 1) {
                minimumAmount = amount.value
                minimumIsExclusive = true
                consumed.insert(index)
                consumed.insert(amount.index)
                continue
            }

            if ["under", "below"].contains(token),
               let amount = numberToken(tokens, from: index + 1) {
                maximumAmount = amount.value
                maximumIsExclusive = true
                consumed.insert(index)
                consumed.insert(amount.index)
                continue
            }

            if ["min", "minimum"].contains(token),
               let amount = numberToken(tokens, from: index + 1) {
                minimumAmount = amount.value
                minimumIsExclusive = false
                consumed.insert(index)
                consumed.insert(amount.index)
                continue
            }

            if ["max", "maximum"].contains(token),
               let amount = numberToken(tokens, from: index + 1) {
                maximumAmount = amount.value
                maximumIsExclusive = false
                consumed.insert(index)
                consumed.insert(amount.index)
                continue
            }

            if token == "more",
               nextToken(tokens, index) == "than",
               let amount = numberToken(tokens, from: index + 2) {
                minimumAmount = amount.value
                minimumIsExclusive = true
                consumed.formUnion(index...amount.index)
                continue
            }

            if token == "less",
               nextToken(tokens, index) == "than",
               let amount = numberToken(tokens, from: index + 2) {
                maximumAmount = amount.value
                maximumIsExclusive = true
                consumed.formUnion(index...amount.index)
                continue
            }

            if token == "at",
               nextToken(tokens, index) == "least",
               let amount = numberToken(tokens, from: index + 2) {
                minimumAmount = amount.value
                minimumIsExclusive = false
                consumed.formUnion(index...amount.index)
                continue
            }

            if token == "at",
               nextToken(tokens, index) == "most",
               let amount = numberToken(tokens, from: index + 2) {
                maximumAmount = amount.value
                maximumIsExclusive = false
                consumed.formUnion(index...amount.index)
            }
        }
    }

    // MARK: - Matching Helpers

    private static func searchableText(for expense: Expense, calendar: Calendar) -> String {
        normalizeForMatching([
            MerchantNormalizer.searchIndex(for: expense, calendar: calendar),
            expense.cleanedMerchantName,
            expense.merchantId ?? "",
            expense.merchantNormalizedKey ?? "",
            expense.merchantDomain ?? "",
            CategoryIcon.displayLabel(for: CategoryResolver.key(for: expense)),
        ].joined(separator: " "))
    }

    private static func searchTermMatches(_ term: String, haystack: String, expense: Expense) -> Bool {
        if haystack.contains(term) { return true }
        return fuzzyMerchantMatches(term, expense: expense)
    }

    private static func fuzzyMerchantMatches(_ term: String, expense: Expense) -> Bool {
        let query = normalizeForMatching(term)
        guard query.count >= 3 else { return false }

        if let canonical = MerchantLogoCatalog.canonicalDisplayName(for: query) {
            let canonicalText = normalizeForMatching(canonical)
            let domainText = MerchantLogoCatalog.domain(for: canonical)
                .map(normalizeForMatching) ?? ""
            let merchantText = merchantSearchText(for: expense)
            if merchantText.contains(canonicalText)
                || (!domainText.isEmpty && merchantText.contains(domainText)) {
                return true
            }
        }

        let candidates = merchantSearchTokens(for: expense)
        return candidates.contains { candidate in
            fuzzyTokenMatches(query: query, candidate: candidate)
        }
    }

    private static func merchantSearchText(for expense: Expense) -> String {
        normalizeForMatching([
            expense.cleanedMerchantName,
            expense.merchant ?? "",
            expense.merchantId ?? "",
            expense.merchantNormalizedKey ?? "",
            expense.merchantDomain ?? ""
        ].joined(separator: " "))
    }

    private static func merchantSearchTokens(for expense: Expense) -> [String] {
        let text = merchantSearchText(for: expense)
        let tokens = text
            .split(separator: " ")
            .map(String.init)
            .filter { $0.count >= 3 }

        var joinedTokens = tokens
        if tokens.count > 1 {
            joinedTokens.append(tokens.joined())
        }
        return deduped(joinedTokens)
    }

    private static func fuzzyTokenMatches(query: String, candidate: String) -> Bool {
        if candidate.contains(query) { return true }
        if query.count >= 4, candidate.hasPrefix(query), candidate.count - query.count <= 3 {
            return true
        }
        if knownShortMerchantAliases.contains(query), candidate.hasPrefix(query) {
            return true
        }

        let limit = max(query.count, candidate.count) >= 8 ? 2 : 1
        return editDistance(query, candidate, maxDistance: limit) <= limit
    }

    private static let knownShortMerchantAliases: Set<String> = [
        "mcd", "ccd", "kfc", "pvr", "hbo", "ups", "cvs"
    ]

    private static func expenseCategoryKeys(for expense: Expense) -> Set<String> {
        var keys = Set<String>()
        let rawCategory = normalizeCategory(expense.category)
        let resolvedKey = normalizeCategory(CategoryResolver.key(for: expense))
        keys.insert(rawCategory)
        keys.insert(resolvedKey)

        if let categoryId = expense.categoryId {
            keys.insert(normalizeCategory(categoryId))
        }
        if let mapped = DefaultCategories.legacyNameToSystemId[rawCategory] {
            keys.insert(normalizeCategory(mapped))
            keys.insert(normalizeCategory(mapped.replacingOccurrences(of: "system_", with: "")))
        }
        if resolvedKey.hasPrefix("system_") {
            keys.insert(String(resolvedKey.dropFirst("system_".count)))
        }
        return keys
    }

    private static func categorySearchKeys(for token: String) -> Set<String>? {
        let normalized = normalizeCategory(token)
        guard let systemId = categoryAliasToSystemId[normalized]
            ?? fuzzyCategorySystemId(for: normalized) else {
            return nil
        }
        var keys: Set<String> = [normalized, normalizeCategory(systemId)]
        if systemId.hasPrefix("system_") {
            keys.insert(String(systemId.dropFirst("system_".count)))
        }
        return keys
    }

    private static var categoryAliasToSystemId: [String: String] {
        var aliases = DefaultCategories.legacyNameToSystemId
        for (alias, systemId) in extraCategoryAliases {
            aliases[alias] = systemId
        }
        var normalizedAliases: [String: String] = [:]
        for (alias, systemId) in aliases {
            normalizedAliases[normalizeCategory(alias)] = normalizeCategory(systemId)
        }
        return normalizedAliases
    }

    private static func fuzzyCategorySystemId(for token: String) -> String? {
        guard token.count >= 5 else { return nil }

        var best: (systemId: String, score: Int)?
        for (alias, systemId) in categoryAliasToSystemId where alias.count >= 5 {
            guard alias.first == token.first else { continue }
            let limit = max(token.count, alias.count) >= 8 ? 2 : 1
            let distance = editDistance(token, alias, maxDistance: limit)
            guard distance <= limit else { continue }

            let score = 100 - distance
            if best == nil || score > best!.score || (score == best!.score && alias.count > token.count) {
                best = (systemId, score)
            }
        }
        return best?.systemId
    }

    private static func merchantGroupSearchTerms(for token: String) -> [String]? {
        let normalized = normalizeForMatching(token)
        guard let terms = merchantGroups[normalized] else { return nil }
        return terms.map(normalizeForMatching).filter { !$0.isEmpty }
    }

    private static func dateRangeContains(_ range: DateInterval, _ date: Date) -> Bool {
        date >= range.start && date < range.end
    }

    // MARK: - Token Helpers

    private static func tokenize(_ value: String) -> [String] {
        normalizeForMatching(value)
            .split(separator: " ")
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private static func normalizeForMatching(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}.\s]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeCategory(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func numberToken(_ tokens: [String], from start: Int) -> (index: Int, value: Decimal)? {
        guard start < tokens.count else { return nil }
        for index in start..<tokens.count {
            if ["than", "and", "or", "to"].contains(tokens[index]) { continue }
            if let value = decimal(from: tokens[index]) {
                return (index, value)
            }
            break
        }
        return nil
    }

    private static func decimal(from token: String) -> Decimal? {
        let cleaned = token
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: #"[^0-9.\-]+"#, with: "", options: .regularExpression)
        guard !cleaned.isEmpty else { return nil }
        return Decimal(string: cleaned)
    }

    private static func editDistance(_ lhs: String, _ rhs: String, maxDistance: Int) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        guard abs(left.count - right.count) <= maxDistance else {
            return maxDistance + 1
        }

        var previous = Array(0...right.count)
        var current = Array(repeating: 0, count: right.count + 1)

        for (leftIndex, leftCharacter) in left.enumerated() {
            current[0] = leftIndex + 1
            var rowMinimum = current[0]

            for (rightIndex, rightCharacter) in right.enumerated() {
                if leftCharacter == rightCharacter {
                    current[rightIndex + 1] = previous[rightIndex]
                } else {
                    current[rightIndex + 1] = min(
                        previous[rightIndex],
                        previous[rightIndex + 1],
                        current[rightIndex]
                    ) + 1
                }
                rowMinimum = min(rowMinimum, current[rightIndex + 1])
            }

            if rowMinimum > maxDistance {
                return maxDistance + 1
            }

            swap(&previous, &current)
        }

        return previous[right.count]
    }

    private static func previousToken(_ tokens: [String], _ index: Int) -> String? {
        guard index - 1 >= 0, index - 1 < tokens.count else { return nil }
        return tokens[index - 1]
    }

    private static func nextToken(_ tokens: [String], _ index: Int) -> String? {
        guard index + 1 < tokens.count else { return nil }
        return tokens[index + 1]
    }

    private static func monthNumber(for token: String) -> Int? {
        [
            "january": 1, "jan": 1,
            "february": 2, "feb": 2,
            "march": 3, "mar": 3,
            "april": 4, "apr": 4,
            "may": 5,
            "june": 6, "jun": 6,
            "july": 7, "jul": 7,
            "august": 8, "aug": 8,
            "september": 9, "sep": 9, "sept": 9,
            "october": 10, "oct": 10,
            "november": 11, "nov": 11,
            "december": 12, "dec": 12,
        ][token]
    }

    private static func quarterNumber(for token: String) -> Int? {
        switch token {
        case "q1", "quarter1", "quarterone": return 1
        case "q2", "quarter2", "quartertwo": return 2
        case "q3", "quarter3", "quarterthree": return 3
        case "q4", "quarter4", "quarterfour": return 4
        default: return nil
        }
    }

    private static func yearNearMonth(tokens: [String], monthIndex: Int) -> Int? {
        yearNear(tokens: tokens, index: monthIndex)
    }

    private static func yearNear(tokens: [String], index: Int) -> Int? {
        if let next = nextToken(tokens, index), let year = Int(next), year >= 1900 {
            return year
        }
        if let previous = previousToken(tokens, index), let year = Int(previous), year >= 1900 {
            return year
        }
        return nil
    }

    private static func deduped(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in values where !seen.contains(value) {
            seen.insert(value)
            result.append(value)
        }
        return result
    }
}
