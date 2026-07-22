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
    /// Total group spend in `currencyCode` (sum of expense settlement
    /// amounts whose settlement currency IS `currencyCode` — foreign
    /// buckets live in `otherCurrencyTotals`, never mis-summed into this).
    public let totalSpent: Decimal
    public let expenseCount: Int
    /// Per-member contribution in `currencyCode`, highest payer first.
    public let perMember: [GroupMemberContribution]
    /// Optional group budget.
    public let budget: Decimal?
    /// Spend that settles in OTHER currencies (rare: imports, legacy rows).
    /// Currencies never sum without a live rate, so these stay separate.
    public let otherCurrencyTotals: [String: Decimal]

    public init(
        currencyCode: String,
        totalSpent: Decimal,
        expenseCount: Int,
        perMember: [GroupMemberContribution],
        budget: Decimal?,
        otherCurrencyTotals: [String: Decimal] = [:]
    ) {
        self.currencyCode = currencyCode
        self.totalSpent = totalSpent
        self.expenseCount = expenseCount
        self.perMember = perMember
        self.budget = budget
        self.otherCurrencyTotals = otherCurrencyTotals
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
        var otherTotals: [String: Decimal] = [:]

        for expense in groupExpenses {
            // Each expense is already frozen into ITS OWN settlement
            // currency (`settlementAmount`). Composer-logged expenses
            // settle in the group currency by construction; anything that
            // settles elsewhere (imports, legacy rows) is bucketed
            // separately — adding ฿ into a $ total made the headline a
            // number in no currency at all.
            let amount = expense.settlementAmount
            guard expense.resolvedSettlementCurrency == currency else {
                otherTotals[expense.resolvedSettlementCurrency, default: 0] += amount
                continue
            }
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
            budget: group.budget,
            otherCurrencyTotals: otherTotals
        )
    }
}

// MARK: - Group statement
//
// The operating picture the group screen leads with:
//
//   Budget            £2,400
//   Committed         £1,750     (paid + still planned)
//   Paid              £1,220
//   Still expected      £530     (planned costs not yet logged)
//   Unsettled           £310     (between members, right now)
//
// All in the group's settlement currency. Planned costs are entered in
// that currency by construction (the group's composer default).
public struct GroupStatement: Equatable, Sendable {
    public let currencyCode: String
    public let budget: Decimal?
    public let paid: Decimal
    public let stillExpected: Decimal
    public let unsettled: Decimal

    public var committed: Decimal { paid + stillExpected }
    /// Budget minus committed — negative means the plan already overshoots.
    public var budgetHeadroom: Decimal? { budget.map { $0 - committed } }
}

public extension GroupSummaryCalculator {
    /// Builds the five-line statement. PURE FORMATTING over spend history —
    /// the `unsettled` line is the ONE debt engine's answer
    /// (`SplitViewModel.groupUnsettledTotal`), passed in by the caller.
    /// This type must never re-derive who owes whom: its old per-member
    /// calculator loop judged every group pairwise, so a simplified group's
    /// statement could disagree with its own debt list.
    static func statement(
        group: SplitGroup,
        expenses: [SplitExpense],
        fallbackCurrency: String,
        unsettled: Decimal
    ) -> GroupStatement {
        let summary = summarize(group: group, expenses: expenses, fallbackCurrency: fallbackCurrency)
        let planned = (group.plannedCosts ?? [])
            .reduce(Decimal.zero) { $0 + max($1.amount, 0) }
        return GroupStatement(
            currencyCode: summary.currencyCode,
            budget: group.budget,
            paid: summary.totalSpent,
            stillExpected: planned,
            unsettled: unsettled
        )
    }
}

