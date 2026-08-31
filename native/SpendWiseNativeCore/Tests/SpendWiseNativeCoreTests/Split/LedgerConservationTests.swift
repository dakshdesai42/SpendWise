import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Ledger conservation (fuzz)
//
// THE INVARIANT that makes a split app trustworthy: money is conserved.
// Across ANY set of expenses and settlements, every debt has an equal and
// opposite credit — so the sum of all members' net positions is exactly
// zero, in every currency. If this ever fails, someone is owed money that
// nobody owes (or vice versa): the ledger has invented or destroyed value.
//
// These generate hundreds of random ledgers and assert the invariant, plus
// the properties debt-simplification and equal-split must preserve. A pure
// pass over the same math the app ships — no network, deterministic seed.

private struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

@Suite("Ledger conservation")
struct LedgerConservationTests {

    private let members = ["a", "b", "c", "d", "e"]

    /// Builds one random group ledger: a handful of expenses (random payer,
    /// random participant subset, equal split) and a few random settlements.
    private func randomLedger(
        _ rng: inout SeededRNG,
        currency: String
    ) -> (expenses: [SplitExpense], settlements: [SplitSettlement]) {
        var expenses: [SplitExpense] = []
        var settlements: [SplitSettlement] = []

        let expenseCount = Int(rng.next() % 6) + 1
        for i in 0..<expenseCount {
            let payer = members[Int(rng.next() % UInt64(members.count))]
            // Random participant subset that always includes the payer.
            var participants = Set([payer])
            for m in members where rng.next() % 2 == 0 { participants.insert(m) }
            guard participants.count >= 2 else { continue }
            let cents = Int(rng.next() % 50_000) + 100        // 1.00 … 500.99
            let amount = Decimal(cents) / 100
            let splits = SplitExpense.equalSplit(
                amount: amount, participants: Array(participants), payer: payer,
                currencyCode: currency
            )
            expenses.append(SplitExpense(
                id: "e\(i)", description: "x", amount: amount, currency: currency,
                paidBy: payer, participants: Array(participants), splitAmounts: splits,
                groupId: "g", createdBy: payer,
                settlementCurrency: currency, fxRateToSettlement: 1
            ))
        }

        let settlementCount = Int(rng.next() % 4)
        for j in 0..<settlementCount {
            let from = members[Int(rng.next() % UInt64(members.count))]
            let to = members[Int(rng.next() % UInt64(members.count))]
            guard from != to else { continue }
            let cents = Int(rng.next() % 20_000) + 100
            settlements.append(SplitSettlement(
                id: "s\(j)", fromUid: from, toUid: to,
                amount: Decimal(cents) / 100, currency: currency,
                note: nil, groupId: "g", createdBy: from, createdAt: Date(),
                settlementCurrency: currency, fxRateToSettlement: 1
            ))
        }
        return (expenses, settlements)
    }

    /// Sum of every member's net (from their own perspective) must be zero.
    @Test("Money is conserved across 500 random ledgers")
    func conservation() {
        var rng = SeededRNG(seed: 0xCAFEBABE)
        for iteration in 0..<500 {
            let (expenses, settlements) = randomLedger(&rng, currency: "USD")
            var total = Decimal(0)
            for member in members {
                let net = SplitBalanceCalculator.balances(
                    currentUid: member, expenses: expenses, settlements: settlements
                ).values.reduce(Decimal(0), +)
                total += net
            }
            // Every dollar owed is owed BY someone TO someone: nets cancel.
            #expect(
                abs((total as NSDecimalNumber).doubleValue) < 0.001,
                "ledger #\(iteration) leaked \(total)"
            )
        }
    }

    /// Debt simplification must not change any member's net position — it
    /// only reroutes WHO pays WHOM, never how much anyone ends up owing.
    @Test("Debt simplification preserves every member's net")
    func simplificationPreservesNets() {
        var rng = SeededRNG(seed: 0x1234_5678)
        for iteration in 0..<300 {
            let (expenses, settlements) = randomLedger(&rng, currency: "USD")

            // Original per-member nets.
            var nets: [String: Decimal] = [:]
            for member in members {
                let net = SplitBalanceCalculator.balances(
                    currentUid: member, expenses: expenses, settlements: settlements
                ).values.reduce(Decimal(0), +)
                if abs((net as NSDecimalNumber).doubleValue) >= 0.005 { nets[member] = net }
            }
            guard !nets.isEmpty else { continue }

            // The simplified transfer set.
            let transfers = SettlementSuggestionCalculator.suggestTransfers(
                netPositions: nets, currency: "USD"
            )

            // Applying the transfers must zero everyone out.
            var afterApplying = nets
            for t in transfers {
                afterApplying[t.fromUid, default: 0] += t.amount   // debtor pays → net rises to 0
                afterApplying[t.toUid, default: 0] -= t.amount     // creditor receives → net falls to 0
            }
            for (member, residual) in afterApplying {
                #expect(
                    abs((residual as NSDecimalNumber).doubleValue) < 0.01,
                    "ledger #\(iteration): \(member) left with \(residual) after simplification"
                )
            }
            // And simplification never invents transfers beyond (people − 1).
            #expect(transfers.count <= max(0, nets.count - 1))
        }
    }

    /// Equal split always distributes EXACTLY the amount — no penny lost or
    /// invented to rounding.
    @Test("Equal split conserves the total to the penny")
    func equalSplitConserves() {
        var rng = SeededRNG(seed: 0x0BADF00D)
        for _ in 0..<1000 {
            let cents = Int(rng.next() % 1_000_000) + 1
            let amount = Decimal(cents) / 100
            let count = Int(rng.next() % 5) + 2
            let parts = Array(members.prefix(count))
            let splits = SplitExpense.equalSplit(
                amount: amount, participants: parts, payer: parts[0], currencyCode: "USD"
            )
            let sum = splits.values.reduce(Decimal(0), +)
            #expect(sum == amount, "split of \(amount) over \(count) summed to \(sum)")
        }
    }
}
