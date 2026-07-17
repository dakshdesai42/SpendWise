import Foundation
import Testing
@testable import SpendWiseNativeCore

/// Friendship story: shared history between two people, derived from
/// expenses, settlements, and groups they both appear in.
struct FriendshipStoryCalculatorTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func expense(
        paidBy: String,
        participants: [String],
        amount: Decimal = 100,
        currency: String = "INR",
        createdAt: Date,
        settlementCurrency: String? = nil,
        rate: Decimal? = nil
    ) -> SplitExpense {
        SplitExpense(
            id: UUID().uuidString, description: "x", amount: amount,
            currency: currency, paidBy: paidBy, participants: participants,
            splitAmounts: [:], groupId: nil, createdBy: paidBy,
            createdAt: createdAt,
            settlementCurrency: settlementCurrency, fxRateToSettlement: rate
        )
    }

    private func settlement(from: String, to: String, createdAt: Date) -> SplitSettlement {
        SplitSettlement(
            id: UUID().uuidString, fromUid: from, toUid: to, amount: 50,
            currency: "INR", groupId: nil, createdBy: from, createdAt: createdAt
        )
    }

    private func group(members: [String]) -> SplitGroup {
        SplitGroup(
            id: UUID().uuidString, name: "G", memberUids: members,
            memberNames: [:], createdBy: members[0]
        )
    }

    @Test
    func emptyWhenNoSharedHistory() {
        let story = FriendshipStoryCalculator.story(
            userId: "a", friendUid: "b",
            expenses: [expense(paidBy: "a", participants: ["a", "c"], createdAt: date(2026, 1, 1))],
            settlements: [settlement(from: "a", to: "c", createdAt: date(2026, 1, 2))],
            groups: [group(members: ["a", "c"])],
            fallbackCurrency: "USD"
        )
        #expect(story.isEmpty)
        #expect(story.sharedGroupCount == 0)
        #expect(story.firstSharedDate == nil)
    }

    @Test
    func countsOnlyExpensesInvolvingBoth() {
        let story = FriendshipStoryCalculator.story(
            userId: "a", friendUid: "b",
            expenses: [
                expense(paidBy: "a", participants: ["a", "b"], amount: 300, createdAt: date(2026, 2, 1)),
                expense(paidBy: "b", participants: ["b", "c"], amount: 999, createdAt: date(2026, 2, 2)),
                expense(paidBy: "c", participants: ["a", "b", "c"], amount: 600, createdAt: date(2026, 2, 3)),
            ],
            settlements: [],
            groups: [],
            fallbackCurrency: "USD"
        )
        #expect(story.sharedExpenseCount == 2)
        #expect(story.totalsByCurrency["INR"] == 900)
    }

    @Test
    func firstSharedDateSpansExpensesAndSettlements() {
        let story = FriendshipStoryCalculator.story(
            userId: "a", friendUid: "b",
            expenses: [expense(paidBy: "a", participants: ["a", "b"], createdAt: date(2026, 3, 10))],
            settlements: [settlement(from: "b", to: "a", createdAt: date(2026, 3, 2))],
            groups: [],
            fallbackCurrency: "USD"
        )
        #expect(story.firstSharedDate == date(2026, 3, 2))
        #expect(story.settlementCount == 1)
    }

    @Test
    func settlementDirectionDoesNotMatter() {
        let story = FriendshipStoryCalculator.story(
            userId: "a", friendUid: "b",
            expenses: [],
            settlements: [
                settlement(from: "a", to: "b", createdAt: date(2026, 4, 1)),
                settlement(from: "b", to: "a", createdAt: date(2026, 4, 2)),
            ],
            groups: [],
            fallbackCurrency: "USD"
        )
        #expect(story.settlementCount == 2)
        #expect(!story.isEmpty)
    }

    @Test
    func sharedGroupsRequireBothMembers() {
        let story = FriendshipStoryCalculator.story(
            userId: "a", friendUid: "b",
            expenses: [expense(paidBy: "a", participants: ["a", "b"], createdAt: date(2026, 5, 1))],
            settlements: [],
            groups: [
                group(members: ["a", "b", "c"]),
                group(members: ["a", "c"]),
                group(members: ["a", "b"]),
            ],
            fallbackCurrency: "USD"
        )
        #expect(story.sharedGroupCount == 2)
    }

    @Test
    func totalsConvertToSettlementCurrencyAndStaySeparate() {
        let story = FriendshipStoryCalculator.story(
            userId: "a", friendUid: "b",
            expenses: [
                // 100 USD at rate 80 → ₹8,000 on the INR ledger.
                expense(paidBy: "a", participants: ["a", "b"], amount: 100, currency: "USD",
                        createdAt: date(2026, 6, 1), settlementCurrency: "INR", rate: 80),
                expense(paidBy: "b", participants: ["a", "b"], amount: 200, currency: "EUR",
                        createdAt: date(2026, 6, 2)),
            ],
            settlements: [],
            groups: [],
            fallbackCurrency: "USD"
        )
        #expect(story.totalsByCurrency["INR"] == 8000)
        #expect(story.totalsByCurrency["EUR"] == 200)
        #expect(story.dominantTotal?.currency == "INR")
    }
}
