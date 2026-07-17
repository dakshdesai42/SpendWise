import Foundation
import Testing
@testable import SpendWiseNativeCore

struct GroupSummaryCalculatorTests {
    private func expense(
        id: String = UUID().uuidString,
        amount: Decimal,
        currency: String = "USD",
        paidBy: String,
        participants: [String],
        splits: [String: Decimal],
        groupId: String,
        settlementCurrency: String? = nil,
        rate: Decimal? = nil
    ) -> SplitExpense {
        SplitExpense(
            id: id, description: "x", amount: amount, currency: currency,
            paidBy: paidBy, participants: participants, splitAmounts: splits,
            groupId: groupId, createdBy: paidBy,
            settlementCurrency: settlementCurrency, fxRateToSettlement: rate
        )
    }

    private func group(currency: String? = "USD", budget: Decimal? = nil) -> SplitGroup {
        SplitGroup(
            id: "g", name: "Trip", memberUids: ["me", "a", "b"],
            memberNames: [:], createdBy: "me", currency: currency, budget: budget
        )
    }

    @Test
    func totalsAndPerMemberContribution() {
        let g = group(budget: 200)
        let expenses = [
            // I paid 90, split 3 ways (30 each).
            expense(amount: 90, paidBy: "me", participants: ["me", "a", "b"],
                    splits: ["me": 30, "a": 30, "b": 30], groupId: "g"),
            // a paid 60, split me/a (30 each).
            expense(amount: 60, paidBy: "a", participants: ["me", "a"],
                    splits: ["me": 30, "a": 30], groupId: "g")
        ]

        let summary = GroupSummaryCalculator.summarize(group: g, expenses: expenses, fallbackCurrency: "USD")

        #expect(summary.currencyCode == "USD")
        #expect(summary.totalSpent == 150)
        #expect(summary.expenseCount == 2)

        // Highest payer first: me(90) → a(60) → b(0).
        #expect(summary.perMember.map(\.memberUid) == ["me", "a", "b"])
        #expect(summary.perMember[0].paid == 90)
        #expect(summary.perMember[0].share == 60)   // 30 + 30
        #expect(summary.perMember[1].paid == 60)
        #expect(summary.perMember[1].share == 60)
        #expect(summary.perMember[2].paid == 0)
        #expect(summary.perMember[2].share == 30)

        // Budget progress 150/200.
        #expect(summary.budgetRemaining == 50)
        #expect(summary.budgetProgress == 0.75)
    }

    @Test
    func totalsUseSettlementCurrencyForMixedCurrencyGroup() {
        let g = group(currency: "INR")
        // $100 dinner in an INR group at rate 80 → ₹8,000.
        let expenses = [
            expense(amount: 100, currency: "USD", paidBy: "me", participants: ["me", "a"],
                    splits: ["me": 50, "a": 50], groupId: "g",
                    settlementCurrency: "INR", rate: 80)
        ]

        let summary = GroupSummaryCalculator.summarize(group: g, expenses: expenses, fallbackCurrency: "USD")
        #expect(summary.currencyCode == "INR")
        #expect(summary.totalSpent == 8000)
        // me paid ₹8,000, consumed ₹4,000; a consumed ₹4,000.
        #expect(summary.perMember.first(where: { $0.memberUid == "me" })?.paid == 8000)
        #expect(summary.perMember.first(where: { $0.memberUid == "a" })?.share == 4000)
    }

    @Test
    func ignoresOtherGroupsAndEmptyIsEmpty() {
        let g = group()
        let expenses = [
            expense(amount: 40, paidBy: "me", participants: ["me", "a"],
                    splits: ["me": 20, "a": 20], groupId: "other")
        ]
        let summary = GroupSummaryCalculator.summarize(group: g, expenses: expenses, fallbackCurrency: "USD")
        #expect(summary.isEmpty)
        #expect(summary.totalSpent == 0)
        #expect(summary.budgetProgress == nil)
    }
}
