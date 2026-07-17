import Foundation

// MARK: - Group summary
//
// Pure analytics over a group's shared expenses, all expressed in the group's
// settlement currency (each expense is converted via its frozen rate, so a
// mixed-currency trip rolls up into one comparable total). Settlements are
// repayments, not spending, so they're excluded from totals.
//
// Note: SplitExpense carries a description, not a category, so a per-category
// breakdown isn't available here — that needs a `category` on SplitExpense.

public struct GroupMemberContribution: Equatable, Sendable, Identifiable {
    public let memberUid: String
    /// Total this member fronted (paid) for the group.
    public let paid: Decimal
    /// Total of this member's own shares (what they consumed).
    public let share: Decimal

    public var id: String { memberUid }

    public init(memberUid: String, paid: Decimal, share: Decimal) {
        self.memberUid = memberUid
        self.paid = paid
        self.share = share
    }
}

public struct GroupSummary: Equatable, Sendable {
    /// The settlement currency everything is expressed in.
    public let currencyCode: String
    /// Total group spend (sum of expense settlement amounts).
    public let totalSpent: Decimal
    public let expenseCount: Int
    /// Per-member contribution, highest payer first.
    public let perMember: [GroupMemberContribution]
    /// Optional group budget.
    public let budget: Decimal?

    public init(
        currencyCode: String,
        totalSpent: Decimal,
        expenseCount: Int,
        perMember: [GroupMemberContribution],
        budget: Decimal?
    ) {
        self.currencyCode = currencyCode
        self.totalSpent = totalSpent
        self.expenseCount = expenseCount
        self.perMember = perMember
        self.budget = budget
    }

    /// 0...(unbounded) fraction of budget used; nil when no budget is set.
    public var budgetProgress: Double? {
        guard let budget, budget > 0 else { return nil }
        return (totalSpent as NSDecimalNumber).doubleValue / (budget as NSDecimalNumber).doubleValue
    }

    /// Remaining budget (can be negative when overspent); nil without a budget.
    public var budgetRemaining: Decimal? {
        guard let budget else { return nil }
        return budget - totalSpent
    }

    public var isEmpty: Bool { expenseCount == 0 }

    public static let empty = GroupSummary(
        currencyCode: "", totalSpent: 0, expenseCount: 0, perMember: [], budget: nil
    )
}

public enum GroupSummaryCalculator {
    /// Summarizes a group's spend in its settlement currency. `expenses` may be
    /// the full set — only this group's are considered.
    public static func summarize(
        group: SplitGroup,
        expenses: [SplitExpense],
        fallbackCurrency: String
    ) -> GroupSummary {
        let groupExpenses = expenses.filter { $0.groupId == group.id }
        let currency = (group.currency?.isEmpty == false) ? group.currency! : fallbackCurrency

        var total: Decimal = 0
        var paidByMember: [String: Decimal] = [:]
        var shareByMember: [String: Decimal] = [:]

        for expense in groupExpenses {
            // Convert each expense into the group's settlement currency so the
            // totals are comparable even on a mixed-currency trip.
            let amount = expense.settlementAmount
            total += amount
            paidByMember[expense.paidBy, default: 0] += amount
            for uid in expense.participants {
                shareByMember[uid, default: 0] += expense.settlementShare(for: uid)
            }
        }

        let perMember = group.memberUids
            .map { uid in
                GroupMemberContribution(
                    memberUid: uid,
                    paid: paidByMember[uid] ?? 0,
                    share: shareByMember[uid] ?? 0
                )
            }
            .sorted { $0.paid > $1.paid }

        return GroupSummary(
            currencyCode: currency,
            totalSpent: total,
            expenseCount: groupExpenses.count,
            perMember: perMember,
            budget: group.budget
        )
    }
}
