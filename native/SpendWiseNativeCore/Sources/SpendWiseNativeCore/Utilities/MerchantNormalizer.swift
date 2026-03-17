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

    public static func normalizedDisplayName(
        from rawNote: String,
        category: String,
        type: EntryType = .expense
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

    public static func searchIndex(for expense: Expense, calendar: Calendar = .current) -> String {
        let merchant = normalizedDisplayName(from: expense.note, category: expense.category, type: expense.type)
        let categoryLabel = CategoryIcon.info(for: expense.category).label
        let amountPlain = NSDecimalNumber(decimal: expense.amount).stringValue
        let amountCurrency = CurrencyFormatter.format(expense.amount, currencyCode: expense.currency)
        let amountTrimmed = amountCurrency.replacingOccurrences(of: ",", with: "")

        let formatterLong = DateFormatter()
        formatterLong.calendar = calendar
        formatterLong.locale = Locale(identifier: "en_US_POSIX")
        formatterLong.dateFormat = "MMMM d yyyy"

        let formatterShort = DateFormatter()
        formatterShort.calendar = calendar
        formatterShort.locale = Locale(identifier: "en_US_POSIX")
        formatterShort.dateFormat = "MMM d"

        let parts = [
            merchant,
            expense.merchant ?? "",
            expense.note,
            categoryLabel,
            expense.category,
            expense.type.rawValue,
            amountPlain,
            amountTrimmed,
            formatterLong.string(from: expense.date),
            formatterShort.string(from: expense.date),
            MonthKeyFormatter.monthKey(for: expense.date, calendar: calendar)
        ]

        return normalizeForMatching(parts.joined(separator: " "))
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
        if let m = merchant, !m.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return MerchantNormalizer.titleCase(m.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return MerchantNormalizer.normalizedDisplayName(from: note, category: category, type: type)
    }
}

public extension UpcomingBill {
    var cleanedMerchantName: String {
        MerchantNormalizer.normalizedDisplayName(from: note, category: category, type: .expense)
    }
}
