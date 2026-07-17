import Foundation

// MARK: - Friendship story
//
// The shared history between two people, told as numbers with warmth:
// how long they've been splitting, how much life they've split, and in
// how many rooms. Derived entirely from existing expenses/settlements/
// groups — no new schema. Pure and deterministic for testing.

public struct FriendshipStory: Equatable, Sendable {
    /// Expenses both people were part of (either as payer or participant).
    public let sharedExpenseCount: Int
    /// Payments recorded between the two, in either direction.
    public let settlementCount: Int
    /// The first shared moment (expense or settlement), i.e. "splitting
    /// since …". nil when there's no history.
    public let firstSharedDate: Date?
    /// Groups that contain both people.
    public let sharedGroupCount: Int
    /// Sum of the FULL amounts of shared expenses, per settlement currency
    /// ("you two have split ₹18,400 of life together"). Never blended
    /// across currencies.
    public let totalsByCurrency: [String: Decimal]

    public var isEmpty: Bool { sharedExpenseCount == 0 && settlementCount == 0 }

    /// The currency carrying the largest shared total — what the headline
    /// tile shows. Deterministic tie-break by code.
    public var dominantTotal: (currency: String, total: Decimal)? {
        totalsByCurrency
            .max { lhs, rhs in
                lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value
            }
            .map { ($0.key, $0.value) }
    }

    public init(
        sharedExpenseCount: Int,
        settlementCount: Int,
        firstSharedDate: Date?,
        sharedGroupCount: Int,
        totalsByCurrency: [String: Decimal]
    ) {
        self.sharedExpenseCount = sharedExpenseCount
        self.settlementCount = settlementCount
        self.firstSharedDate = firstSharedDate
        self.sharedGroupCount = sharedGroupCount
        self.totalsByCurrency = totalsByCurrency
    }
}

public enum FriendshipStoryCalculator {
    public static func story(
        userId: String,
        friendUid: String,
        expenses: [SplitExpense],
        settlements: [SplitSettlement],
        groups: [SplitGroup],
        fallbackCurrency: String
    ) -> FriendshipStory {
        func involves(_ expense: SplitExpense, _ uid: String) -> Bool {
            expense.paidBy == uid || expense.participants.contains(uid)
        }

        let shared = expenses.filter { involves($0, userId) && involves($0, friendUid) }

        let mutualSettlements = settlements.filter {
            ($0.fromUid == userId && $0.toUid == friendUid)
                || ($0.fromUid == friendUid && $0.toUid == userId)
        }

        var totals: [String: Decimal] = [:]
        for expense in shared {
            let code = expense.settlementCurrency?.isEmpty == false
                ? expense.settlementCurrency!
                : (expense.currency.isEmpty ? fallbackCurrency : expense.currency)
            totals[code, default: 0] += expense.settlementAmount
        }

        let firstDate = (shared.map(\.createdAt) + mutualSettlements.map(\.createdAt)).min()

        let sharedGroups = groups.filter {
            $0.memberUids.contains(userId) && $0.memberUids.contains(friendUid)
        }

        return FriendshipStory(
            sharedExpenseCount: shared.count,
            settlementCount: mutualSettlements.count,
            firstSharedDate: firstDate,
            sharedGroupCount: sharedGroups.count,
            totalsByCurrency: totals
        )
    }
}
