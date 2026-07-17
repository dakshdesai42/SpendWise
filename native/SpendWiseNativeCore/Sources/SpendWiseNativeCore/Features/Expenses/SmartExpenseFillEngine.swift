import Foundation

public struct SmartExpenseFillSuggestion: Equatable, Sendable {
    public let merchant: String
    public let category: String
    public let categoryId: String?
    public let amount: Decimal?
    public let date: Date?
    public let matchCount: Int
    public let sourceExpenseId: String?

    public init(
        merchant: String,
        category: String,
        categoryId: String? = nil,
        amount: Decimal? = nil,
        date: Date? = nil,
        matchCount: Int,
        sourceExpenseId: String? = nil
    ) {
        self.merchant = merchant
        self.category = category
        self.categoryId = categoryId
        self.amount = amount
        self.date = date
        self.matchCount = matchCount
        self.sourceExpenseId = sourceExpenseId
    }
}

public enum SmartExpenseFillEngine {
    public static func suggestion(
        for merchant: String,
        recentExpenses: [Expense],
        entryType: EntryType,
        currencyCode: String,
        referenceDate: Date = Date(),
        calendar: Calendar = .current,
        maxMatches: Int = 12
    ) -> SmartExpenseFillSuggestion? {
        let normalizedMerchant = normalize(merchant)
        guard normalizedMerchant.count >= 3 else { return nil }

        let inputTokens = Set(tokens(normalizedMerchant))
        guard !inputTokens.isEmpty else { return nil }

        let matches = recentExpenses
            .filter { $0.type == entryType }
            .compactMap { expense -> ScoredExpense? in
                let candidate = merchantName(for: expense)
                let score = matchScore(
                    input: normalizedMerchant,
                    inputTokens: inputTokens,
                    candidate: normalize(candidate)
                )
                guard score >= 80 else { return nil }
                return ScoredExpense(expense: expense, merchant: candidate, score: score)
            }
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.expense.date > $1.expense.date
            }

        guard let strongest = matches.first else { return nil }

        let strongestScore = strongest.score
        let usableMatches = Array(matches
            .filter { $0.score >= max(80, strongestScore - 15) }
            .prefix(maxMatches))

        let category = categorySuggestion(from: usableMatches)
        let sameCurrencyAmounts = usableMatches
            .filter { $0.expense.currency.caseInsensitiveCompare(currencyCode) == .orderedSame }
            .map(\.expense.amount)
            .filter { $0 > .zero }

        return SmartExpenseFillSuggestion(
            merchant: strongest.merchant,
            category: category.category,
            categoryId: category.categoryId,
            amount: medianAmount(from: sameCurrencyAmounts),
            date: nextExpectedDate(from: usableMatches.map(\.expense.date), referenceDate: referenceDate, calendar: calendar),
            matchCount: usableMatches.count,
            sourceExpenseId: strongest.expense.id
        )
    }

    private struct ScoredExpense {
        let expense: Expense
        let merchant: String
        let score: Int
    }

    private struct CategoryHit: Hashable {
        let category: String
        let categoryId: String?
    }

    private static func merchantName(for expense: Expense) -> String {
        if let merchant = expense.merchant?.trimmingCharacters(in: .whitespacesAndNewlines),
           !merchant.isEmpty {
            return merchant
        }
        return expense.cleanedMerchantName
    }

    private static func categorySuggestion(from matches: [ScoredExpense]) -> CategoryHit {
        var counts: [CategoryHit: Int] = [:]
        var mostRecent: [CategoryHit: Date] = [:]

        for match in matches {
            let hit = CategoryHit(
                category: match.expense.category,
                categoryId: match.expense.categoryId
            )
            counts[hit, default: 0] += 1
            if mostRecent[hit].map({ match.expense.date > $0 }) ?? true {
                mostRecent[hit] = match.expense.date
            }
        }

        return counts.keys.max { left, right in
            let leftCount = counts[left] ?? 0
            let rightCount = counts[right] ?? 0
            if leftCount != rightCount { return leftCount < rightCount }
            return (mostRecent[left] ?? .distantPast) < (mostRecent[right] ?? .distantPast)
        } ?? CategoryHit(category: "other", categoryId: nil)
    }

    private static func medianAmount(from amounts: [Decimal]) -> Decimal? {
        guard !amounts.isEmpty else { return nil }
        let sorted = amounts.sorted()
        return sorted[sorted.count / 2]
    }

    private static func nextExpectedDate(
        from dates: [Date],
        referenceDate: Date,
        calendar: Calendar
    ) -> Date? {
        let days = dates
            .map { calendar.startOfDay(for: $0) }
            .sorted()
        guard days.count >= 2 else { return nil }

        let intervals = zip(days.dropLast(), days.dropFirst()).compactMap { previous, next -> Int? in
            calendar.dateComponents([.day], from: previous, to: next).day
        }.filter { $0 > 0 }

        guard !intervals.isEmpty else { return nil }
        let sortedIntervals = intervals.sorted()
        let medianInterval = sortedIntervals[sortedIntervals.count / 2]

        guard (6...8).contains(medianInterval) || (27...35).contains(medianInterval) else {
            return nil
        }

        var next = calendar.date(byAdding: .day, value: medianInterval, to: days.last ?? referenceDate)
        let today = calendar.startOfDay(for: referenceDate)
        while let candidate = next, candidate < today {
            next = calendar.date(byAdding: .day, value: medianInterval, to: candidate)
        }
        return next
    }

    private static func matchScore(input: String, inputTokens: Set<String>, candidate: String) -> Int {
        guard !candidate.isEmpty else { return 0 }
        if candidate == input { return 100 }
        if candidate.hasPrefix(input) || input.hasPrefix(candidate) { return 92 }

        let candidateTokens = Set(tokens(candidate))
        guard !candidateTokens.isEmpty else { return 0 }
        if inputTokens.isSubset(of: candidateTokens) || candidateTokens.isSubset(of: inputTokens) {
            return 88
        }

        let overlap = inputTokens.intersection(candidateTokens).count
        guard overlap > 0 else { return 0 }
        let smallerCount = min(inputTokens.count, candidateTokens.count)
        return overlap == smallerCount && smallerCount >= 2 ? 82 : 0
    }

    private static func normalize(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func tokens(_ normalizedValue: String) -> [String] {
        normalizedValue
            .split(separator: " ")
            .map(String.init)
            .filter { token in
                token.count >= 3 && !token.allSatisfy(\.isNumber)
            }
    }
}
