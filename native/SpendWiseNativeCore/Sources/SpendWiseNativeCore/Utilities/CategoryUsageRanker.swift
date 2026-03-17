import Foundation

public enum CategoryUsageRanker {
    /// Splits `categories` into (top, rest) based on how frequently each appears
    /// in `recentExpenses` (by `categoryId`).
    ///
    /// - Parameters:
    ///   - categories: All available categories to rank.
    ///   - recentExpenses: Recent expenses used to compute frequency.
    ///   - limit: Maximum number of categories in the "top" bucket.
    /// - Returns: A tuple where `top` contains the most-used categories (up to `limit`)
    ///   and `rest` contains everything else, preserving `sortOrder`.
    public static func ranked(
        categories: [SpendCategory],
        recentExpenses: [Expense],
        limit: Int = 4
    ) -> (top: [SpendCategory], rest: [SpendCategory]) {
        guard !categories.isEmpty else { return ([], []) }

        // Count occurrences by categoryId
        var counts: [String: Int] = [:]
        for expense in recentExpenses {
            if let catId = expense.categoryId, !catId.isEmpty {
                counts[catId, default: 0] += 1
            }
        }

        // Sort categories by usage count descending, then by sortOrder ascending for ties
        let sorted = categories.sorted { a, b in
            let countA = counts[a.id] ?? 0
            let countB = counts[b.id] ?? 0
            if countA != countB { return countA > countB }
            return a.sortOrder < b.sortOrder
        }

        // Only include categories that were actually used in the top bucket
        let usedCategories = sorted.filter { (counts[$0.id] ?? 0) > 0 }
        let topIds = Set(usedCategories.prefix(limit).map(\.id))

        let top = categories.filter { topIds.contains($0.id) }
            .sorted { (counts[$0.id] ?? 0) > (counts[$1.id] ?? 0) }

        let rest = categories.filter { !topIds.contains($0.id) }

        return (top, rest)
    }
}
