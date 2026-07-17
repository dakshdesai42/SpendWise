import Foundation

public enum MerchantNormalizer {
    private static let canonicalMerchants: [(matchers: [String], name: String)] = [
        (["uber eats", "ubereats"], "Uber Eats"),
        (["help.uber.com", "uber trip", "uber *trip", "uber bv", "uber"], "Uber"),
        (["doordash", "door dash"], "DoorDash"),
        (["grubhub"], "Grubhub"),
        (["chipotle"], "Chipotle"),
        (["trader joe", "trader joe's"], "Trader Joe's"),
        (["netflix"], "Netflix"),
        (["spotify"], "Spotify"),
        (["amazon"], "Amazon"),
        (["waymo"], "Waymo"),
        (["lyft"], "Lyft"),
        (["cvs"], "CVS"),
        (["walgreens"], "Walgreens"),
        (["walmart"], "Walmart"),
        (["target"], "Target"),
        (["gym", "fitness"], "Gym Membership"),
        (["rent"], "Rent"),
        (["paycheck", "salary"], "Paycheck")
    ]

    private static let noisyPrefixes = [
        "debit card purchase ",
        "pos debit ",
        "card purchase ",
        "purchase authorized on ",
        "ach debit ",
        "ach web ",
        "ach withdrawal ",
        "payment to ",
        "withdrawal ",
        "checkcard "
    ]

    private static let removableTokens: Set<String> = [
        "pending", "visa", "debit", "card", "purchase", "payment",
        "authorized", "auth", "online", "txn", "ref", "reference",
        "store", "help", "com", "inc", "llc"
    ]

    /// Memoized: normalization runs ~7 regex passes and is called for every
    /// visible row on every render. NSCache is thread-safe and self-evicting;
    /// the explicit limit keeps it from ballooning between memory warnings.
    private static let displayNameCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 1000
        return cache
    }()

    public static func normalizedDisplayName(
        from rawNote: String,
        category: String,
        type: EntryType = .expense
    ) -> String {
        let cacheKey = "\(rawNote)|\(category)|\(type.rawValue)" as NSString
        if let cached = displayNameCache.object(forKey: cacheKey) {
            return cached as String
        }
        let result = computeNormalizedDisplayName(from: rawNote, category: category, type: type)
        displayNameCache.setObject(result as NSString, forKey: cacheKey)
        return result
    }

    private static func computeNormalizedDisplayName(
        from rawNote: String,
        category: String,
        type: EntryType
    ) -> String {
        let trimmed = rawNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return fallbackLabel(category: category, type: type)
        }

        let folded = normalizeForMatching(trimmed)
        for entry in canonicalMerchants {
            if entry.matchers.contains(where: { folded.contains($0) }) {
                return entry.name
            }
        }

        var cleaned = trimmed
        for prefix in noisyPrefixes {
            if folded.hasPrefix(prefix) {
                cleaned = String(trimmed.dropFirst(prefix.count))
                break
            }
        }

        cleaned = cleaned.replacingOccurrences(
            of: #"https?://[^\s]+"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"[*_/\\]+"#,
            with: " ",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"[#][A-Za-z0-9-]+"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"\b\d{3,}\b"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"\s{2,}"#,
            with: " ",
            options: .regularExpression
        )
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        let filteredWords = cleaned
            .split(separator: " ")
            .map(String.init)
            .filter { token in
                let normalized = normalizeForMatching(token)
                guard !normalized.isEmpty else { return false }
                if removableTokens.contains(normalized) { return false }
                if normalized.count <= 2, normalized.allSatisfy(\.isNumber) { return false }
                return true
            }

        let collapsed = filteredWords.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.isEmpty {
            return fallbackLabel(category: category, type: type)
        }

        return titleCase(collapsed)
    }

    public static func matchesSearch(_ query: String, expense: Expense, calendar: Calendar = .current) -> Bool {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return true }

        let haystack = searchIndex(for: expense, calendar: calendar)
        let tokens = tokenize(trimmedQuery)
        return tokens.allSatisfy { haystack.contains($0) }
    }

    /// Memoized per expense content — rebuilding the index ran two
    /// DateFormatter allocations + regex folding per expense per keystroke.
    private static let searchIndexCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 2000
        return cache
    }()

    /// DateFormatter is NOT thread-safe; these shared instances are mutated
    /// (calendar) and read per call, so all use goes through `formatterLock`.
    private static let formatterLock = NSLock()

    private static let searchFormatterLong: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMMM d yyyy"
        return f
    }()

    private static let searchFormatterShort: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d"
        return f
    }()

    private static func formattedDates(for date: Date, calendar: Calendar) -> (long: String, short: String) {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        searchFormatterLong.calendar = calendar
        searchFormatterShort.calendar = calendar
        return (searchFormatterLong.string(from: date), searchFormatterShort.string(from: date))
    }

    public static func searchIndex(for expense: Expense, calendar: Calendar = .current) -> String {
        let cacheKey = "\(expense.id)|\(expense.note)|\(expense.merchant ?? "")|\(expense.amount)|\(expense.category)|\(expense.date.timeIntervalSince1970)" as NSString
        if let cached = searchIndexCache.object(forKey: cacheKey) {
            return cached as String
        }

        let merchant = normalizedDisplayName(from: expense.note, category: expense.category, type: expense.type)
        let categoryLabel = CategoryIcon.info(for: expense.category).label
        let amountPlain = NSDecimalNumber(decimal: expense.amount).stringValue
        let amountCurrency = CurrencyFormatter.format(expense.amount, currencyCode: expense.currency)
        let amountTrimmed = amountCurrency.replacingOccurrences(of: ",", with: "")

        let dates = formattedDates(for: expense.date, calendar: calendar)

        let parts = [
            merchant,
            expense.merchant ?? "",
            expense.note,
            categoryLabel,
            expense.category,
            expense.type.rawValue,
            amountPlain,
            amountTrimmed,
            dates.long,
            dates.short,
            MonthKeyFormatter.monthKey(for: expense.date, calendar: calendar)
        ]

        let index = normalizeForMatching(parts.joined(separator: " "))
        searchIndexCache.setObject(index as NSString, forKey: cacheKey)
        return index
    }

    private static func fallbackLabel(category: String, type: EntryType) -> String {
        if type == .income {
            return CategoryIcon.info(for: category).label
        }
        return CategoryIcon.info(for: category).label
    }

    private static func normalizeForMatching(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}\s]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func tokenize(_ value: String) -> [String] {
        normalizeForMatching(value)
            .split(separator: " ")
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    static func titleCase(_ value: String) -> String {
        value
            .split(separator: " ")
            .map { token in
                let upper = token.uppercased()
                if upper.count <= 4 && upper == token {
                    return upper
                }

                let lower = token.lowercased()
                switch lower {
                case "cvs":
                    return "CVS"
                case "asu":
                    return "ASU"
                default:
                    return lower.prefix(1).uppercased() + lower.dropFirst()
                }
            }
            .joined(separator: " ")
    }
}

public extension Expense {
    var cleanedMerchantName: String {
        MerchantIdentityResolver.identity(for: self).displayName
    }
}

public extension UpcomingBill {
    var cleanedMerchantName: String {
        MerchantIdentityResolver.identity(fromRawNote: note, category: category, type: .expense).displayName
    }
}
