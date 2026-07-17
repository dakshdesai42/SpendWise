import Foundation
import Observation

// MARK: - MerchantDetailViewModel
//
// Powers the merchant detail screen: everything SpendWise knows about one
// merchant, aggregated from the last N months of expenses. The merchant
// intelligence section on Dashboard computes similar stats for two months —
// this widens the window and adds the full transaction list.

@MainActor
@Observable
public final class MerchantDetailViewModel {
    public struct MonthSpend: Identifiable, Equatable {
        public let month: String   // "yyyy-MM"
        public let label: String   // "Jan"
        public let total: Decimal

        public var id: String { month }
    }

    public private(set) var isLoading = false
    public private(set) var errorMessage: String?

    /// Matching expenses, newest first.
    public private(set) var transactions: [Expense] = []
    /// One entry per month in the window, oldest first (chart order).
    public private(set) var monthlySpend: [MonthSpend] = []
    public private(set) var totalSpent: Decimal = .zero
    public private(set) var averageAmount: Decimal = .zero
    public private(set) var transactionCount = 0
    /// True when any matching expense is linked to a recurring rule.
    public private(set) var isRecurring = false
    /// Dominant category key across matching expenses (for the header icon).
    public private(set) var primaryCategory = "other"

    private let expensesService: ExpensesService

    public init(expensesService: ExpensesService) {
        self.expensesService = expensesService
    }

    /// Loads and aggregates the merchant's history over the trailing window.
    public func load(
        userId: String,
        merchant: String,
        monthsBack: Int = 6,
        now: Date = Date()
    ) async {
        guard !userId.isEmpty, !merchant.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        // Build the month window, oldest → newest.
        var months: [String] = []
        var cursor = MonthKeyFormatter.monthKey(for: now)
        for _ in 0..<monthsBack {
            months.append(cursor)
            guard let previous = MonthKeyNavigator.previousMonth(from: cursor) else { break }
            cursor = previous
        }
        months.reverse()

        do {
            // Fetch all months concurrently; a missing month is just empty.
            let monthExpenses = try await withThrowingTaskGroup(
                of: (String, [Expense]).self,
                returning: [String: [Expense]].self
            ) { group in
                for month in months {
                    group.addTask { [expensesService] in
                        (month, (try? await expensesService.expenses(userId: userId, month: month)) ?? [])
                    }
                }
                var result: [String: [Expense]] = [:]
                for try await (month, expenses) in group {
                    result[month] = expenses
                }
                return result
            }

            let targetIdentity = MerchantIdentityResolver.identity(forMerchant: merchant)
            let targetId = targetIdentity?.id ?? "merchant:\(MerchantIdentityResolver.normalizedKey(for: merchant))"
            var matched: [Expense] = []
            var perMonth: [String: Decimal] = [:]

            for month in months {
                for expense in monthExpenses[month] ?? [] {
                    guard expense.type == .expense,
                          MerchantIdentityResolver.identity(for: expense).id == targetId else { continue }
                    matched.append(expense)
                    perMonth[month, default: .zero] += expense.amount
                }
            }

            transactions = matched.sorted { $0.date > $1.date }
            transactionCount = matched.count
            totalSpent = matched.reduce(.zero) { $0 + $1.amount }
            averageAmount = transactionCount > 0
                ? totalSpent / Decimal(transactionCount)
                : .zero
            isRecurring = matched.contains { $0.isRecurring || $0.recurringId != nil }
            primaryCategory = Self.dominantCategory(in: matched)
            monthlySpend = months.map { month in
                MonthSpend(
                    month: month,
                    label: Self.shortLabel(for: month),
                    total: perMonth[month] ?? .zero
                )
            }
        } catch {
            errorMessage = "Couldn't load this merchant's history. Pull to refresh to try again."
        }
    }

    // MARK: - Helpers

    private static func dominantCategory(in expenses: [Expense]) -> String {
        var counts: [String: Int] = [:]
        for expense in expenses {
            counts[expense.category, default: 0] += 1
        }
        return counts.max { $0.value < $1.value }?.key ?? "other"
    }

    private static let shortMonthFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMM"; return f
    }()

    private static func shortLabel(for monthKey: String) -> String {
        guard let date = MonthKeyNavigator.date(from: monthKey) else { return monthKey }
        return shortMonthFormatter.string(from: date)
    }
}
