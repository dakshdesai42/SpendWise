import Foundation

// MARK: - QuickEntryParser
//
// Turns a phrase like "starbucks 6.50 yesterday" into structured entry
// fields. Fully on-device, deterministic, and order-agnostic:
//
//   "starbucks 6.50 yesterday"   → Starbucks, 6.50, yesterday
//   "$12 uber"                   → Uber, 12, today
//   "rent 1200 last friday"      → Rent, 1200, most recent Friday (prev week if today)
//   "chai 20"                    → Chai, 20, today
//
// The parser only claims what it recognizes — everything else stays as the
// merchant. Category is intentionally NOT parsed here; the on-device
// MerchantCategoryLearner already suggests it from the merchant, and the
// logo catalog resolves the icon. One phrase, every field filled.

public struct ParsedQuickEntry: Equatable, Sendable {
    public var amount: Decimal?
    public var merchant: String
    /// Nil when no date phrase was found (caller keeps its default — today).
    public var date: Date?
    /// "daily" / "weekly" / "monthly" / "yearly" when the phrase contained a
    /// recurrence word ("weekly", "hafta", "mahine", "roj"...). Nil otherwise.
    public var recurrence: String?

    public init(amount: Decimal?, merchant: String, date: Date?, recurrence: String? = nil) {
        self.amount = amount
        self.merchant = merchant
        self.date = date
        self.recurrence = recurrence
    }
}

public enum QuickEntryParser {
    /// Parses a quick-add phrase. Returns nil when nothing structured was
    /// recognized (no amount and no date) — i.e. the text is just a merchant
    /// name and the caller shouldn't treat it as a smart phrase.
    public static func parse(
        _ input: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ParsedQuickEntry? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var tokens = trimmed.split(separator: " ").map(String.init)
        var amount: Decimal?
        var date: Date?
        var recurrence: String?

        // --- Date phrases (consume their tokens) ---
        var dateTokenIndices: Set<Int> = []
        var index = 0
        while index < tokens.count {
            let lower = cleanToken(tokens[index])
            if let dayOffset = relativeDayOffset(for: lower) {
                // "today/aaj/aje", "yesterday/kal/kale", "parso" — the app's
                // users write in English, Hinglish, and Gujarati; expenses
                // are about the PAST, so ambiguous words (kal) resolve
                // backwards.
                date = calendar.date(byAdding: .day, value: dayOffset, to: now)
                dateTokenIndices.insert(index)
            } else if let frequency = recurrenceFrequency(for: lower) {
                // "weekly/hafta/athvadiyu", "monthly/mahine", "roj"… —
                // consume a preceding "har"/"dar"/"every" too ("har hafte").
                recurrence = frequency
                dateTokenIndices.insert(index)
                if index > 0, ["har", "dar", "every"].contains(cleanToken(tokens[index - 1])) {
                    dateTokenIndices.insert(index - 1)
                }
            } else if let weekday = weekdayNumber(for: lower, calendar: calendar) {
                let isLast = index > 0 && cleanToken(tokens[index - 1]) == "last"
                date = mostRecent(weekday: weekday, before: now, calendar: calendar, forcePreviousWeek: isLast)
                dateTokenIndices.insert(index)
                if isLast { dateTokenIndices.insert(index - 1) }
            } else if let month = monthNumber(for: lower, calendar: calendar) {
                // Explicit dates: "june 5", "5 june", "june 5th", "5th june".
                var dayIndex: Int?
                if index + 1 < tokens.count,
                   !dateTokenIndices.contains(index + 1),
                   let _ = dayNumber(from: tokens[index + 1]) {
                    dayIndex = index + 1
                } else if index > 0,
                          !dateTokenIndices.contains(index - 1),
                          let _ = dayNumber(from: tokens[index - 1]) {
                    dayIndex = index - 1
                }
                if let dayIndex,
                   let day = dayNumber(from: tokens[dayIndex]),
                   let resolved = resolvedDate(month: month, day: day, now: now, calendar: calendar) {
                    date = resolved
                    dateTokenIndices.insert(index)
                    dateTokenIndices.insert(dayIndex)
                }
            } else if let day = ordinalDayNumber(from: lower) {
                // Bare ordinal ("on the 5th") — most recent past occurrence.
                if let resolved = resolvedDate(day: day, now: now, calendar: calendar) {
                    date = resolved
                    dateTokenIndices.insert(index)
                }
            }
            index += 1
        }

        // Consume dangling "on"/"the" before a date token so they don't
        // pollute the merchant ("coffee on june 5", "coffee on the 5th").
        //
        // WALKS BACK, plural. This iterated a snapshot of the indices and so
        // only ever removed ONE filler word: "on the 5th" lost "the" and kept
        // "on", leaving the merchant as "coffee on". Consecutive fillers are
        // ordinary phrasing, so keep stepping while the previous token is one.
        for i in dateTokenIndices.sorted() {
            var previous = i - 1
            while previous >= 0,
                  !dateTokenIndices.contains(previous),
                  ["on", "the"].contains(cleanToken(tokens[previous])) {
                dateTokenIndices.insert(previous)
                previous -= 1
            }
        }

        // --- Amount (first money-looking token; consume it) ---
        var amountTokenIndex: Int?
        for (i, token) in tokens.enumerated() where !dateTokenIndices.contains(i) {
            if let value = moneyValue(from: token) {
                amount = value
                amountTokenIndex = i
                break
            }
        }

        guard amount != nil || date != nil || recurrence != nil else { return nil }

        // --- Merchant = whatever's left ---
        var merchantTokens: [String] = []
        for (i, token) in tokens.enumerated() {
            if dateTokenIndices.contains(i) || i == amountTokenIndex { continue }
            merchantTokens.append(token)
        }
        let merchant = merchantTokens.joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return ParsedQuickEntry(amount: amount, merchant: merchant, date: date, recurrence: recurrence)
    }

    // MARK: - Multilingual lexicon (English + Hinglish + Gujarati)
    //
    // SpendWise's users type transliterated Hindi/Gujarati ("iphone hafta",
    // "chai kal 20"). No ML needed — a lexicon makes the parser fluent, and
    // it's deterministic and testable. Spelling variants are deliberate;
    // transliteration has no single spelling.

    /// Day offset from today for relative-day words. Negative = past.
    /// "kal"/"kale" are famously ambiguous (yesterday OR tomorrow) — in an
    /// expense tracker the past reading is right ~always.
    static func relativeDayOffset(for word: String) -> Int? {
        switch word {
        case "today", "aaj", "aj", "aaje", "aje":
            return 0
        case "yesterday", "kal", "kaal", "kale", "gaikale":
            return -1
        case "parso", "parson", "paraso", "parmadivse":
            return -2
        default:
            return nil
        }
    }

    /// Recurrence frequency for cadence words. Returns the app's canonical
    /// frequency raw values.
    static func recurrenceFrequency(for word: String) -> String? {
        switch word {
        case "daily", "roj", "roz", "roje", "rojinda", "darroj":
            return "daily"
        case "weekly", "hafta", "hafte", "haftay", "saptah", "saptahik",
             "athvadiyu", "athvadiya", "athwadiyu", "athwadiya":
            return "weekly"
        case "monthly", "mahina", "mahine", "mahino", "maheena", "maheene", "masik":
            return "monthly"
        case "yearly", "annually", "salana", "varshik", "varsh":
            return "yearly"
        default:
            return nil
        }
    }

    // MARK: - Money

    /// "6.50", "$12", "₹1,200", "1200" → Decimal. Rejects plain words and
    /// anything with more than 2 decimal places (likely an ID, not money).
    static func moneyValue(from token: String) -> Decimal? {
        var cleaned = token
        // Strip leading currency symbols and trailing punctuation.
        while let first = cleaned.first, "₹$€£¥".contains(first) {
            cleaned.removeFirst()
        }
        cleaned = cleaned.replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty else { return nil }

        // Digits with at most one decimal point of 1-2 places.
        let pattern = #"^\d+(\.\d{1,2})?$"#
        guard cleaned.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return Decimal(string: cleaned)
    }

    // MARK: - Explicit dates ("june 5", "5th")

    /// Lowercased token with surrounding punctuation stripped ("june," → "june").
    static func cleanToken(_ token: String) -> String {
        token.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    }

    /// 1...12 for full or short month names ("june", "jun").
    static func monthNumber(for word: String, calendar: Calendar) -> Int? {
        let full = calendar.monthSymbols.map { $0.lowercased() }
        let short = calendar.shortMonthSymbols.map { $0.lowercased() }
        if let i = full.firstIndex(of: word) { return i + 1 }
        if let i = short.firstIndex(of: word) { return i + 1 }
        return nil
    }

    /// 1...31 from "5", "05", "5th", "21st" — used only NEXT TO a month name
    /// (a bare number on its own is an amount, not a date).
    static func dayNumber(from token: String) -> Int? {
        let cleaned = cleanToken(token)
        let pattern = #"^(\d{1,2})(st|nd|rd|th)?$"#
        guard cleaned.range(of: pattern, options: .regularExpression) != nil else { return nil }
        let digits = cleaned.prefix(while: \.isNumber)
        guard let day = Int(digits), (1...31).contains(day) else { return nil }
        return day
    }

    /// 1...31 only when the ordinal suffix is present ("5th") — the suffix is
    /// what distinguishes a date from an amount.
    static func ordinalDayNumber(from token: String) -> Int? {
        let cleaned = cleanToken(token)
        let pattern = #"^\d{1,2}(st|nd|rd|th)$"#
        guard cleaned.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return dayNumber(from: cleaned)
    }

    /// Month + day → the most recent occurrence on or before `now`
    /// (a future month/day this year means last year's).
    static func resolvedDate(month: Int, day: Int, now: Date, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.year], from: now)
        components.month = month
        components.day = day
        components.hour = 12
        guard let candidate = calendar.date(from: components) else { return nil }
        // Reject invalid dates Calendar silently rolled over (e.g. Feb 30 → Mar 2).
        let check = calendar.dateComponents([.month, .day], from: candidate)
        guard check.month == month, check.day == day else { return nil }

        if candidate > now {
            var previousYear = components
            previousYear.year = (components.year ?? 0) - 1
            return calendar.date(from: previousYear)
        }
        return candidate
    }

    /// Bare day-of-month → that day this month, or last month if it's still
    /// ahead of us.
    static func resolvedDate(day: Int, now: Date, calendar: Calendar) -> Date? {
        var components = calendar.dateComponents([.year, .month], from: now)
        components.day = day
        components.hour = 12
        guard let candidate = calendar.date(from: components),
              calendar.component(.day, from: candidate) == day else { return nil }
        if candidate > now {
            return calendar.date(byAdding: .month, value: -1, to: candidate)
        }
        return candidate
    }

    // MARK: - Weekdays

    /// 1...7 (calendar numbering) for full or short weekday names.
    static func weekdayNumber(for word: String, calendar: Calendar) -> Int? {
        let full = calendar.weekdaySymbols.map { $0.lowercased() }
        let short = calendar.shortWeekdaySymbols.map { $0.lowercased() }
        if let i = full.firstIndex(of: word) { return i + 1 }
        if let i = short.firstIndex(of: word) { return i + 1 }
        return nil
    }

    /// Most recent occurrence of `weekday` on or before `now`. Saying just
    /// "tuesday" on a Tuesday means today; "last tuesday" means a week back.
    static func mostRecent(
        weekday: Int,
        before now: Date,
        calendar: Calendar,
        forcePreviousWeek: Bool
    ) -> Date? {
        let current = calendar.component(.weekday, from: now)
        var delta = (current - weekday + 7) % 7
        if forcePreviousWeek && delta == 0 {
            delta = 7
        }
        return calendar.date(byAdding: .day, value: -delta, to: now)
    }
}
