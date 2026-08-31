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
        /// False when this month could not be read. `total` is 0 in that
        /// case, but it means "unknown", not "spent nothing" — the chart
        /// should draw it differently rather than as a confident zero bar.
        public let isAvailable: Bool

        public var id: String { month }

        public init(month: String, label: String, total: Decimal, isAvailable: Bool = true) {
            self.month = month
            self.label = label
            self.total = total
            self.isAvailable = isAvailable
        }
    }

    public private(set) var isLoading = false
    public private(set) var errorMessage: String?

    /// Months in the window that could not be read. Non-empty means the
    /// totals below are understated and the UI must say so.
    public private(set) var unavailableMonths: [String] = []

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
        unavailableMonths = []

        // Fetch all months concurrently.
        //
        // A month that FAILS is not a month with no spending. This used
        // to be `(try? …) ?? []`, which turned a dropped connection into
        // a confident zero: the total silently under-reported, the chart
        // drew a real-looking zero bar, and nothing on screen said
        // anything had gone wrong. `nil` now means "unknown" and is
        // reported; only a genuine empty month is empty.
        let monthResults = await withTaskGroup(
            of: (String, [Expense]?).self,
            returning: [String: [Expense]?].self
        ) { group in
            for month in months {
                group.addTask { [expensesService] in
                    (month, try? await expensesService.expenses(userId: userId, month: month))
                }
            }
            var result: [String: [Expense]?] = [:]
            for await (month, expenses) in group {
                result[month] = expenses
            }
            return result
        }

        let failedMonths = months.filter { monthResults[$0] == .some(nil) }
        unavailableMonths = failedMonths
        let monthExpenses = monthResults.compactMapValues { $0 }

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
                total: perMonth[month] ?? .zero,
                // A month we couldn't read is drawn as unknown, not as a
                // month where nothing was spent.
                isAvailable: !failedMonths.contains(month)
            )
        }

        // Say so when the picture is incomplete. Every month failing is
        // reported differently from one or two, because the totals below are
        // then meaningless rather than merely understated.
        if failedMonths.count == months.count, !months.isEmpty {
            errorMessage = "Couldn't load this merchant's history. Pull to refresh to try again."
        } else if !failedMonths.isEmpty {
            errorMessage = failedMonths.count == 1
                ? "One month couldn't be loaded, so these totals are incomplete."
                : "\(failedMonths.count) months couldn't be loaded, so these totals are incomplete."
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
