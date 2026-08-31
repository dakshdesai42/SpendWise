import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Money math audit
//
// Characterization tests for everything that touches an amount. Two kinds:
//
//   • LOCKED IN — the behaviour is correct and these keep it correct.
//   • FIXED — a bug the 2026-07 audit found, now corrected. The test states
//     what was wrong, so nobody reintroduces it by "simplifying" the fix.
//
// See docs/MONEY_AND_ERROR_AUDIT.md for the full list.
//
// Nothing in this file depends on the AppContainer / LiveQuery / SplitLedger
// work, so it compiles and runs independently of that.

private func dec(_ string: String) -> Decimal { Decimal(string: string)! }

private func at(_ offset: TimeInterval) -> Date {
    Date(timeIntervalSince1970: 1_700_000_000 + offset)
}

private func bill(
    _ id: String,
    amount: Decimal,
    paidBy: String,
    splits: [String: Decimal],
    currency: String = "USD",
    settlementCurrency: String? = nil,
    fxRate: Decimal? = nil,
    groupId: String? = nil
) -> SplitExpense {
    SplitExpense(
        id: id,
        description: "bill-\(id)",
        amount: amount,
        currency: currency,
        paidBy: paidBy,
        participants: Array(splits.keys).sorted(),
        splitAmounts: splits,
        groupId: groupId,
        createdBy: paidBy,
        createdAt: at(0),
        settlementCurrency: settlementCurrency,
        fxRateToSettlement: fxRate
    )
}

private func payment(
    _ id: String,
    from: String,
    to: String,
    amount: Decimal,
    currency: String = "USD",
    settlementCurrency: String? = nil,
    fxRate: Decimal? = nil
) -> SplitSettlement {
    SplitSettlement(
        id: id,
        fromUid: from,
        toUid: to,
        amount: amount,
        currency: currency,
        createdBy: from,
        createdAt: at(0),
        settlementCurrency: settlementCurrency,
        fxRateToSettlement: fxRate
    )
}

private func spend(
    _ id: String,
    _ amount: Decimal,
    currency: String = "USD",
    category: String = "food",
    type: EntryType = .expense,
    splitShare: Decimal? = nil,
    amountHome: Decimal? = nil,
    exchangeRate: Decimal? = nil
) -> Expense {
    Expense(
        id: id, userId: "me", note: id,
        category: category,
        amount: amount,
        amountHome: amountHome,
        exchangeRate: exchangeRate,
        currency: currency,
        date: at(0), month: "2026-07", type: type,
        splitShareAmount: splitShare,
        splitExpenseId: splitShare == nil ? nil : "shared-1"
    )
}

// MARK: - Splitting a bill

@Suite("Money: splitting a bill")
struct SplitAllocationMathTests {

    /// The classic. £10 three ways is 3.33 each with a penny left over.
    @Test("LOCKED IN — an equal split always sums back to the exact total")
    func equalSplitSumsToTotal() {
        for total in ["10.00", "0.01", "100.00", "33.33", "999999.99", "7.77"] {
            for people in 2...9 {
                let participants = (0..<people).map { "u\($0)" }
                let splits = SplitExpense.equalSplit(
                    amount: dec(total), participants: participants, payer: "u0"
                , currencyCode: "USD")
                let sum = splits.values.reduce(Decimal(0), +)
                #expect(sum == dec(total), "\(total) over \(people) summed to \(sum)")
            }
        }
    }

    @Test("LOCKED IN — the rounding remainder lands on the payer, not on a random person")
    func remainderGoesToThePayer() {
        let splits = SplitExpense.equalSplit(
            amount: dec("10.00"), participants: ["a", "b", "c"], payer: "b"
        , currencyCode: "USD")

        #expect(splits["a"] == dec("3.33"))
        #expect(splits["c"] == dec("3.33"))
        // 10.00 − 3.33 − 3.33 = 3.34
        #expect(splits["b"] == dec("3.34"))
    }

    @Test("LOCKED IN — a payer outside the participant list cannot lose the remainder")
    func remainderWithForeignPayer() {
        let splits = SplitExpense.equalSplit(
            amount: dec("10.00"), participants: ["a", "b", "c"], payer: "stranger"
        , currencyCode: "USD")

        #expect(splits.values.reduce(Decimal(0), +) == dec("10.00"))
        #expect(splits["stranger"] == nil)
    }

    @Test("LOCKED IN — an empty participant list allocates nothing rather than crashing")
    func emptyParticipants() {
        #expect(SplitExpense.equalSplit(amount: dec("10.00"), participants: [], payer: "a", currencyCode: "USD").isEmpty)
    }

    @Test("LOCKED IN — a single participant owes the whole bill")
    func singleParticipant() {
        let splits = SplitExpense.equalSplit(
            amount: dec("10.00"), participants: ["a"], payer: "a"
        , currencyCode: "USD")
        #expect(splits == ["a": dec("10.00")])
    }

    /// FIXED — money used to go missing when a uid appeared twice.
    ///
    /// `equalSplit` divided by `participants.count` (which counted the
    /// duplicate) but wrote shares into a dictionary (which collapsed it),
    /// then computed the remainder against the inflated count. A £30 bill
    /// over ["a", "a", "b"] stored £20 and lost a tenner.
    ///
    /// The fix dedupes before dividing. Not reachable from today's UI, which
    /// builds participants from a Set — but a new entry point would have
    /// walked straight into it.
    @Test("FIXED — a duplicated participant no longer loses money")
    func duplicateParticipantIsDeduped() {
        let splits = SplitExpense.equalSplit(
            amount: dec("30.00"), participants: ["a", "a", "b"], payer: "a"
        , currencyCode: "USD")

        #expect(splits.values.reduce(Decimal(0), +) == dec("30.00"))
        #expect(splits.count == 2)
        // Two real people: 15 each, no remainder to place.
        #expect(splits["a"] == dec("15.00"))
        #expect(splits["b"] == dec("15.00"))
    }

    @Test("FIXED — deduping keeps the remainder deterministic when the payer is absent")
    func duplicateParticipantRemainderTarget() {
        // 10.00 over a and b (a listed twice) = 5.00 each, no remainder.
        // 10.00 over a, b, c with a duplicate and an off-bill payer must
        // still place the odd penny on the first participant, in order.
        let splits = SplitExpense.equalSplit(
            amount: dec("10.00"), participants: ["b", "b", "a", "c"], payer: "stranger"
        , currencyCode: "USD")

        #expect(splits.values.reduce(Decimal(0), +) == dec("10.00"))
        // "b" is first in the deduped order, so it absorbs the penny.
        #expect(splits["b"] == dec("3.34"))
        #expect(splits["a"] == dec("3.33"))
        #expect(splits["c"] == dec("3.33"))
    }

    @Test("LOCKED IN — weighted allocation sums to the exact total for every shape")
    func weightedAllocationSums() {
        let cases: [(String, [String: Decimal])] = [
            ("100.00", ["a": 1, "b": 1, "c": 1]),
            ("100.00", ["a": 2, "b": 1]),
            ("0.03", ["a": 1, "b": 1, "c": 1]),
            ("19.99", ["a": 1, "b": 3, "c": 7]),
            ("1000000.00", ["a": 1, "b": 1, "c": 1, "d": 1, "e": 1, "f": 1, "g": 1])
        ]

        for (total, weights) in cases {
            let splits = SplitAllocationCalculator.allocate(
                amount: dec(total), weights: weights, payer: "a"
            , currencyCode: "USD")
            let sum = splits?.values.reduce(Decimal(0), +)
            #expect(sum == dec(total), "\(total) with \(weights) summed to \(String(describing: sum))")
        }
    }

    @Test("LOCKED IN — a zero-weight participant stays on the bill owing nothing")
    func zeroWeightParticipantKept() {
        let splits = SplitAllocationCalculator.allocate(
            amount: dec("90.00"), weights: ["a": 1, "b": 2, "c": 0], payer: "a"
        , currencyCode: "USD")

        #expect(splits?["c"] == 0)
        #expect(splits?.values.reduce(Decimal(0), +) == dec("90.00"))
    }

    @Test("LOCKED IN — invalid weight sets are refused instead of guessed at")
    func invalidWeightsRefused() {
        // Nothing to weigh.
        #expect(SplitAllocationCalculator.allocate(amount: dec("10"), weights: [:], payer: "a", currencyCode: "USD") == nil)
        // All zero — no basis for a split.
        #expect(SplitAllocationCalculator.allocate(amount: dec("10"), weights: ["a": 0, "b": 0], payer: "a", currencyCode: "USD") == nil)
        // A negative weight would hand someone a negative share.
        #expect(SplitAllocationCalculator.allocate(amount: dec("10"), weights: ["a": -1, "b": 2], payer: "a", currencyCode: "USD") == nil)
        // Zero and negative totals are not bills.
        #expect(SplitAllocationCalculator.allocate(amount: 0, weights: ["a": 1], payer: "a", currencyCode: "USD") == nil)
        #expect(SplitAllocationCalculator.allocate(amount: dec("-5"), weights: ["a": 1], payer: "a", currencyCode: "USD") == nil)
    }

    @Test("LOCKED IN — percentages must add to 100 before any money moves")
    func percentagesMustTotal100() {
        #expect(SplitAllocationCalculator.fromPercentages(
            amount: dec("200.00"), percentages: ["a": 60, "b": 40], payer: "a"
        , currencyCode: "USD")?.values.reduce(Decimal(0), +) == dec("200.00"))

        // 90% would silently drop a tenth of the bill.
        #expect(SplitAllocationCalculator.fromPercentages(
            amount: dec("200.00"), percentages: ["a": 60, "b": 30], payer: "a"
        , currencyCode: "USD") == nil)
        #expect(SplitAllocationCalculator.fromPercentages(
            amount: dec("200.00"), percentages: ["a": 60, "b": 50], payer: "a"
        , currencyCode: "USD") == nil)
    }

    @Test("LOCKED IN — thirds by percentage still reconcile to the cent")
    func awkwardPercentages() {
        let splits = SplitAllocationCalculator.fromPercentages(
            amount: dec("100.00"),
            percentages: [
                "a": dec("33.33"), "b": dec("33.33"), "c": dec("33.34")
            ],
            payer: "a"
        , currencyCode: "USD")
        #expect(splits?.values.reduce(Decimal(0), +) == dec("100.00"))
    }

    @Test("LOCKED IN — share counts allocate proportionally and exactly")
    func sharesAllocate() {
        // The couple carries 2, everyone else 1: 4 shares over £100.
        let splits = SplitAllocationCalculator.fromShares(
            amount: dec("100.00"), shares: ["couple": 2, "b": 1, "c": 1], payer: "b"
        , currencyCode: "USD")

        #expect(splits?["b"] == dec("25.00"))
        #expect(splits?["c"] == dec("25.00"))
        #expect(splits?.values.reduce(Decimal(0), +) == dec("100.00"))
        #expect(SplitAllocationCalculator.fromShares(
            amount: dec("100.00"), shares: ["a": -1, "b": 1], payer: "a"
        , currencyCode: "USD") == nil)
    }

    /// FIXED — a manual assignment is now SETTLED before it is stored.
    ///
    /// `isBalanced` accepts an assignment within a penny of the total, so a
    /// human typing 33.33 three times for a £100 bill is not blocked over
    /// rounding. That tolerance was never meant to reach storage, but the
    /// calculator had no way to close the gap — the one screen that did it
    /// wrote the logic out inline, and nothing tested it.
    ///
    /// `settled(total:assigned:payer:)` is now that step, and the composer
    /// calls it. Every split method puts its remainder on the payer.
    @Test("FIXED — a penny-short manual assignment is settled onto the payer before saving")
    func manualAmountsSettleOntoThePayer() {
        let assigned = ["a": dec("33.33"), "b": dec("33.33"), "c": dec("33.33")]

        // Still accepted for entry — the user is not blocked mid-typing.
        #expect(SplitAllocationCalculator.isBalanced(total: dec("100.00"), assigned: assigned, currencyCode: "USD"))
        #expect(SplitAllocationCalculator.remainingAmount(total: dec("100.00"), assigned: assigned) == dec("0.01"))

        // But what gets STORED adds up exactly.
        let settled = SplitAllocationCalculator.settled(
            total: dec("100.00"), assigned: assigned, payer: "b"
        , currencyCode: "USD")
        #expect(settled?.values.reduce(Decimal(0), +) == dec("100.00"))
        #expect(settled?["b"] == dec("33.34"))
        #expect(settled?["a"] == dec("33.33"))
    }

    @Test("FIXED — an over-assignment by a penny is settled the same way")
    func manualAmountsSettleOverAssignment() {
        let assigned = ["a": dec("50.00"), "b": dec("50.01")]

        let settled = SplitAllocationCalculator.settled(
            total: dec("100.00"), assigned: assigned, payer: "a"
        , currencyCode: "USD")
        #expect(settled?.values.reduce(Decimal(0), +) == dec("100.00"))
        #expect(settled?["a"] == dec("49.99"))
    }

    @Test("FIXED — settling refuses an assignment that is genuinely wrong, rather than papering over it")
    func settledRefusesRealImbalance() {
        // More than a rounding penny out: a validation failure, not dust.
        #expect(SplitAllocationCalculator.settled(
            total: dec("100.00"), assigned: ["a": dec("60"), "b": dec("30")], payer: "a"
        , currencyCode: "USD") == nil)
        // Negative entries are never dust.
        #expect(SplitAllocationCalculator.settled(
            total: dec("100.00"), assigned: ["a": dec("110"), "b": dec("-10")], payer: "a"
        , currencyCode: "USD") == nil)
    }

    @Test("FIXED — an already-exact assignment is returned untouched")
    func settledLeavesExactAssignmentsAlone() {
        let exact = ["a": dec("40.00"), "b": dec("60.00")]
        #expect(SplitAllocationCalculator.settled(total: dec("100.00"), assigned: exact, payer: "a", currencyCode: "USD") == exact)
    }

    @Test("FIXED — when the payer is not on the bill, settling is still deterministic")
    func settledFallsBackDeterministically() {
        let assigned = ["z": dec("33.33"), "a": dec("33.33"), "m": dec("33.33")]

        let settled = SplitAllocationCalculator.settled(
            total: dec("100.00"), assigned: assigned, payer: "not-here"
        , currencyCode: "USD")
        // Alphabetically first, so two devices agree.
        #expect(settled?["a"] == dec("33.34"))
        #expect(settled?.values.reduce(Decimal(0), +) == dec("100.00"))
    }

    @Test("LOCKED IN — over-assignment and negative entries are not balanced")
    func manualAmountsRejectBadInput() {
        #expect(!SplitAllocationCalculator.isBalanced(
            total: dec("100.00"), assigned: ["a": dec("60"), "b": dec("60")]
        , currencyCode: "USD"))
        #expect(!SplitAllocationCalculator.isBalanced(
            total: dec("100.00"), assigned: ["a": dec("110"), "b": dec("-10")]
        , currencyCode: "USD"))
    }
}

// MARK: - Who owes whom

@Suite("Money: balances")
struct SplitBalanceMathTests {

    @Test("LOCKED IN — one bill produces equal and opposite balances")
    func balancesAreSymmetric() {
        let expenses = [bill("e1", amount: dec("60.00"), paidBy: "me", splits: ["me": dec("20"), "you": dec("20"), "them": dec("20")])]

        let mine = SplitBalanceCalculator.balances(currentUid: "me", expenses: expenses, settlements: [])
        let yours = SplitBalanceCalculator.balances(currentUid: "you", expenses: expenses, settlements: [])

        #expect(mine["you"] == dec("20"))
        #expect(yours["me"] == dec("-20"))
        #expect(mine["you"]! + yours["me"]! == 0)
    }

    /// The headline promise of the settle-up flow.
    @Test("LOCKED IN — paying what you owe takes the balance to zero")
    func settlementZeroesTheBalance() {
        let expenses = [bill("e1", amount: dec("50.00"), paidBy: "me", splits: ["me": dec("25"), "you": dec("25")])]
        let payments = [payment("s1", from: "you", to: "me", amount: dec("25.00"))]

        let after = SplitBalanceCalculator.balances(currentUid: "me", expenses: expenses, settlements: payments)

        // The dust filter removes anything under a cent, so an exactly
        // settled pair disappears from the map entirely.
        #expect(after["you"] == nil)
        #expect(SplitBalanceCalculator.totalOwedToYou(after) == 0)
        #expect(SplitBalanceCalculator.totalYouOwe(after) == 0)
    }

    @Test("LOCKED IN — an overpayment flips the balance rather than clamping at zero")
    func overpaymentFlips() {
        let expenses = [bill("e1", amount: dec("50.00"), paidBy: "me", splits: ["me": dec("25"), "you": dec("25")])]
        let payments = [payment("s1", from: "you", to: "me", amount: dec("40.00"))]

        let after = SplitBalanceCalculator.balances(currentUid: "me", expenses: expenses, settlements: payments)
        #expect(after["you"] == dec("-15"))
    }

    /// Rules validate the top-level amount but cannot iterate `splitAmounts`,
    /// so a tampered client could store a negative share to invent a debt.
    @Test("LOCKED IN — a negative stored share cannot move money")
    func negativeSharesAreClamped() {
        let expenses = [bill("e1", amount: dec("50.00"), paidBy: "me", splits: ["me": dec("50"), "you": dec("-999")])]

        let balances = SplitBalanceCalculator.balances(currentUid: "me", expenses: expenses, settlements: [])
        #expect(balances["you"] == nil)
    }

    @Test("LOCKED IN — a negative settlement amount cannot move money either")
    func negativeSettlementsAreClamped() {
        let payments = [payment("s1", from: "you", to: "me", amount: dec("-100"))]
        let balances = SplitBalanceCalculator.balances(currentUid: "me", expenses: [], settlements: payments)
        #expect(balances.isEmpty)
    }

    @Test("LOCKED IN — sub-penny dust is dropped instead of shown as a debt")
    func dustIsDropped() {
        let expenses = [bill("e1", amount: dec("0.02"), paidBy: "me", splits: ["me": dec("0.01"), "you": dec("0.005")])]

        let balances = SplitBalanceCalculator.balances(currentUid: "me", expenses: expenses, settlements: [])
        #expect(balances["you"] == nil)
    }

    @Test("LOCKED IN — a bill you are not on does not touch your balances")
    func unrelatedBillsIgnored() {
        let expenses = [bill("e1", amount: dec("50.00"), paidBy: "a", splits: ["a": dec("25"), "b": dec("25")])]
        #expect(SplitBalanceCalculator.balances(currentUid: "me", expenses: expenses, settlements: []).isEmpty)
    }

    @Test("LOCKED IN — currencies are kept in separate buckets, never summed blind")
    func currenciesStaySeparate() {
        let expenses = [
            bill("usd", amount: dec("100.00"), paidBy: "me", splits: ["me": dec("50"), "you": dec("50")], currency: "USD"),
            bill("inr", amount: dec("1000.00"), paidBy: "me", splits: ["me": dec("500"), "you": dec("500")], currency: "INR")
        ]

        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "me", expenses: expenses, settlements: []
        )

        #expect(byCurrency["USD"]?["you"] == dec("50"))
        #expect(byCurrency["INR"]?["you"] == dec("500"))
        #expect(byCurrency.keys.count == 2)
    }

    /// BY DESIGN, and pinned so it stays deliberate: `balances(currentUid:)`
    /// sums the per-currency buckets together.
    ///
    /// That is correct for a single-currency ledger and wrong for a mixed
    /// one, which is why nothing in the app calls it — every balance surface
    /// uses `balancesByCurrency`. This test exists so that if someone ever
    /// reaches for the simpler-looking helper, the trap is written down.
    @Test("BY DESIGN — the single-currency helper adds unlike currencies, so only use it on one")
    func mixedCurrencyRollupIsMeaningless() {
        let expenses = [
            bill("usd", amount: dec("100.00"), paidBy: "me", splits: ["me": dec("50"), "you": dec("50")], currency: "USD"),
            bill("inr", amount: dec("1000.00"), paidBy: "me", splits: ["me": dec("500"), "you": dec("500")], currency: "INR")
        ]

        let flat = SplitBalanceCalculator.balances(currentUid: "me", expenses: expenses, settlements: [])
        #expect(flat["you"] == dec("550"))

        // The one the app actually uses keeps them apart.
        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "me", expenses: expenses, settlements: []
        )
        #expect(byCurrency["USD"]?["you"] == dec("50"))
        #expect(byCurrency["INR"]?["you"] == dec("500"))
    }

    @Test("LOCKED IN — a frozen FX rate converts into the settlement currency")
    func frozenRateApplies() {
        let expenses = [bill(
            "e1", amount: dec("100.00"), paidBy: "me",
            splits: ["me": dec("50"), "you": dec("50")],
            currency: "USD", settlementCurrency: "INR", fxRate: dec("80")
        )]

        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "me", expenses: expenses, settlements: []
        )
        #expect(byCurrency["INR"]?["you"] == dec("4000"))
        #expect(byCurrency["USD"] == nil)
    }

    @Test("LOCKED IN — a missing or nonsensical FX rate falls back to 1, never to zero")
    func rateFallback() {
        let zeroRate = bill(
            "e1", amount: dec("100.00"), paidBy: "me",
            splits: ["me": dec("50"), "you": dec("50")],
            currency: "USD", settlementCurrency: "USD", fxRate: 0
        )
        let negativeRate = bill(
            "e2", amount: dec("100.00"), paidBy: "me",
            splits: ["me": dec("50"), "you": dec("50")],
            currency: "USD", settlementCurrency: "USD", fxRate: dec("-80")
        )

        #expect(zeroRate.resolvedRate == 1)
        #expect(negativeRate.resolvedRate == 1)

        let balances = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "me", expenses: [zeroRate, negativeRate], settlements: []
        )
        #expect(balances["USD"]?["you"] == dec("100"))
    }

    @Test("LOCKED IN — large amounts stay exact, with no floating-point drift")
    func largeAmountsAreExact() {
        // Just under the server's billion cap, split two ways.
        let expenses = [bill(
            "e1", amount: dec("999999999.99"), paidBy: "me",
            splits: ["me": dec("499999999.99"), "you": dec("500000000.00")]
        )]

        let balances = SplitBalanceCalculator.balances(currentUid: "me", expenses: expenses, settlements: [])
        #expect(balances["you"] == dec("500000000.00"))
    }

    /// The one every float-money bug hides behind: 0.1 + 0.2 == 0.3.
    @Test("LOCKED IN — repeated small amounts do not accumulate float error")
    func noFloatingPointDrift() {
        let expenses = (0..<100).map {
            bill("e\($0)", amount: dec("0.20"), paidBy: "me", splits: ["me": dec("0.10"), "you": dec("0.10")])
        }

        let balances = SplitBalanceCalculator.balances(currentUid: "me", expenses: expenses, settlements: [])
        #expect(balances["you"] == dec("10.00"))
    }

    @Test("LOCKED IN — the owed/owe totals split positives from negatives correctly")
    func totalsSplitBySign() {
        let balances: [String: Decimal] = ["a": dec("30"), "b": dec("-12.50"), "c": dec("7.25")]

        #expect(SplitBalanceCalculator.totalOwedToYou(balances) == dec("37.25"))
        #expect(SplitBalanceCalculator.totalYouOwe(balances) == dec("12.50"))
    }
}

// MARK: - Settle up

@Suite("Money: settle-up plans")
struct SettlementSuggestionMathTests {

    private func netsOf(_ transfers: [SuggestedTransfer]) -> [String: Decimal] {
        var nets: [String: Decimal] = [:]
        for transfer in transfers {
            nets[transfer.fromUid, default: 0] += transfer.amount
            nets[transfer.toUid, default: 0] -= transfer.amount
        }
        return nets
    }

    @Test("LOCKED IN — the plan cancels exactly the positions it was given")
    func planReproducesTheNets() {
        let positions: [String: Decimal] = [
            "a": dec("-30.00"), "b": dec("10.00"), "c": dec("20.00")
        ]

        let transfers = SettlementSuggestionCalculator.suggestTransfers(netPositions: positions)
        let applied = netsOf(transfers)

        // Paying moves a position toward zero, so the plan's effect must be
        // the exact negation of every position.
        for (uid, net) in positions {
            #expect(
                applied[uid, default: 0] + net == 0,
                "\(uid): position \(net), plan applies \(applied[uid, default: 0])"
            )
        }
    }

    @Test("LOCKED IN — nobody is ever asked to pay themselves, and no amount is negative")
    func planIsWellFormed() {
        let positions: [String: Decimal] = [
            "a": dec("-45.50"), "b": dec("-12.25"), "c": dec("33.75"), "d": dec("24.00")
        ]

        let transfers = SettlementSuggestionCalculator.suggestTransfers(netPositions: positions)
        #expect(!transfers.isEmpty)
        for transfer in transfers {
            #expect(transfer.fromUid != transfer.toUid)
            #expect(transfer.amount > 0)
        }
    }

    @Test("LOCKED IN — a settled group needs no payments")
    func settledGroupNeedsNothing() {
        #expect(SettlementSuggestionCalculator.suggestTransfers(netPositions: [:]).isEmpty)
        #expect(SettlementSuggestionCalculator.suggestTransfers(netPositions: ["a": 0, "b": 0]).isEmpty)
        // One person cannot owe themselves.
        #expect(SettlementSuggestionCalculator.suggestTransfers(netPositions: ["a": dec("10")]).isEmpty)
    }

    @Test("LOCKED IN — a plan never needs more payments than people minus one")
    func planIsBounded() {
        let positions: [String: Decimal] = [
            "a": dec("-10"), "b": dec("-20"), "c": dec("-30"),
            "d": dec("15"), "e": dec("25"), "f": dec("20")
        ]

        let transfers = SettlementSuggestionCalculator.suggestTransfers(netPositions: positions)
        #expect(transfers.count <= positions.count - 1)
    }

    @Test("LOCKED IN — two people who exactly mirror each other settle in one payment")
    func twinsSettleInOne() {
        let transfers = SettlementSuggestionCalculator.suggestTransfers(
            netPositions: ["a": dec("-42.00"), "b": dec("42.00")], currency: "USD"
        )

        #expect(transfers.count == 1)
        #expect(transfers.first?.fromUid == "a")
        #expect(transfers.first?.toUid == "b")
        #expect(transfers.first?.amount == dec("42.00"))
        #expect(transfers.first?.currency == "USD")
    }

    /// Disjoint pairs must not be cross-matched into a longer chain.
    @Test("LOCKED IN — independent pairs settle independently")
    func disjointPocketsStaySeparate() {
        let transfers = SettlementSuggestionCalculator.suggestTransfers(netPositions: [
            "a": dec("-10.00"), "b": dec("10.00"),
            "c": dec("-25.00"), "d": dec("25.00")
        ])

        #expect(transfers.count == 2)
        let pairs = Set(transfers.map { [$0.fromUid, $0.toUid].sorted().joined(separator: "-") })
        #expect(pairs == ["a-b", "c-d"])
    }

    @Test("LOCKED IN — the same ledger always produces the same plan on every device")
    func planIsDeterministic() {
        let positions: [String: Decimal] = [
            "a": dec("-15.00"), "b": dec("-15.00"), "c": dec("30.00")
        ]

        let first = SettlementSuggestionCalculator.suggestTransfers(netPositions: positions)
        for _ in 0..<25 {
            let again = SettlementSuggestionCalculator.suggestTransfers(netPositions: positions)
            #expect(again == first)
        }
    }

    /// FIXED — a near-twin match no longer asks for more than is owed.
    ///
    /// The "exact twin" phase treats two positions within a penny of each
    /// other as equal so a single payment can retire both. It used to pay the
    /// DEBTOR's figure, so positions of −10.009 and +10.000 produced a
    /// £10.009 payment — the payer overcharged by the difference.
    ///
    /// It now pays the smaller of the two. Nobody is ever asked for more than
    /// they owe, and the sub-penny remainder is below the dust threshold every
    /// balance surface already applies.
    @Test("FIXED — a near-twin match never overcharges the payer")
    func twinMatchingNeverOvercharges() {
        let transfers = SettlementSuggestionCalculator.suggestTransfers(
            netPositions: ["a": dec("-10.009"), "b": dec("10.000")]
        )

        #expect(transfers.count == 1)
        #expect(transfers.first?.amount == dec("10.000"))
    }

    @Test("FIXED — the same holds when the creditor is the larger side")
    func twinMatchingTakesTheSmallerSideEitherWay() {
        let transfers = SettlementSuggestionCalculator.suggestTransfers(
            netPositions: ["a": dec("-10.000"), "b": dec("10.009")]
        )

        #expect(transfers.count == 1)
        #expect(transfers.first?.amount == dec("10.000"))
    }

    /// The property that matters across every shape: a plan must never ask
    /// anyone to pay more than their position.
    @Test("FIXED — no suggested payment ever exceeds what the payer owes")
    func noPaymentExceedsTheDebt() {
        let shapes: [[String: Decimal]] = [
            ["a": dec("-10.009"), "b": dec("10.000")],
            ["a": dec("-30.00"), "b": dec("10.00"), "c": dec("20.00")],
            ["a": dec("-45.50"), "b": dec("-12.25"), "c": dec("33.75"), "d": dec("24.00")],
            ["a": dec("-0.999"), "b": dec("0.995"), "c": dec("0.004")]
        ]

        for positions in shapes {
            let transfers = SettlementSuggestionCalculator.suggestTransfers(netPositions: positions)
            var paid: [String: Decimal] = [:]
            for transfer in transfers {
                paid[transfer.fromUid, default: 0] += transfer.amount
            }
            for (uid, total) in paid {
                let owed = -(positions[uid] ?? 0)
                #expect(total <= owed, "\(uid) asked to pay \(total) against a debt of \(owed)")
            }
        }
    }

    /// End to end: two bills, derive everyone's net, run the plan, record the
    /// payments, and check the ledger is square.
    ///
    /// Note what "square" means here. The plan settles NET positions, so
    /// after paying it every person's net is zero — but individual PAIRWISE
    /// rows can remain non-zero, because the plan deliberately reroutes debt
    /// (c pays a instead of paying b). That is the intended Splitwise
    /// behaviour and the reason group screens judge "settled" on nets rather
    /// than on pairs.
    @Test("LOCKED IN — paying the suggested plan takes everyone's net to zero")
    func ledgerRoundTripSettles() {
        let expenses = [
            bill("e1", amount: dec("90.00"), paidBy: "a", splits: ["a": dec("30"), "b": dec("30"), "c": dec("30")]),
            bill("e2", amount: dec("30.00"), paidBy: "b", splits: ["a": dec("10"), "b": dec("10"), "c": dec("10")])
        ]

        var nets: [String: Decimal] = [:]
        for uid in ["a", "b", "c"] {
            let balances = SplitBalanceCalculator.balances(currentUid: uid, expenses: expenses, settlements: [])
            nets[uid] = balances.values.reduce(Decimal(0), +)
        }
        // Sanity: a fronted 90 and owes 40 of it; the nets must cancel.
        #expect(nets["a"] == dec("50"))
        #expect(nets.values.reduce(Decimal(0), +) == 0)

        let plan = SettlementSuggestionCalculator.suggestTransfers(netPositions: nets)
        let payments = plan.enumerated().map {
            payment("s\($0.offset)", from: $0.element.fromUid, to: $0.element.toUid, amount: $0.element.amount)
        }

        for uid in ["a", "b", "c"] {
            let after = SplitBalanceCalculator.balances(currentUid: uid, expenses: expenses, settlements: payments)
            let net = after.values.reduce(Decimal(0), +)
            #expect(net == 0, "\(uid) is not square: net \(net) from \(after)")
        }
    }
}

// MARK: - Personal totals

@Suite("Money: personal totals")
struct PersonalTotalsMathTests {

    @Test("LOCKED IN — income and spending are counted separately")
    func incomeIsNotSpending() {
        let summary = ExpenseSummaryCalculator.summarize([
            spend("a", dec("40.00")),
            spend("b", dec("2.50")),
            spend("pay", dec("1000.00"), type: .income)
        ], homeCurrency: "USD")

        #expect(summary.totalSpent == dec("42.50"))
        #expect(summary.totalIncome == dec("1000.00"))
        #expect(summary.transactionCount == 2)
    }

    @Test("LOCKED IN — a split expense costs your budget only your share")
    func splitLinkedCountsYourShare() {
        let summary = ExpenseSummaryCalculator.summarize([
            spend("dinner", dec("2000.00"), splitShare: dec("500.00"))
        ], homeCurrency: "USD")
        #expect(summary.totalSpent == dec("500.00"))

        let budget = BudgetSpendingCalculator.summarize([
            spend("dinner", dec("2000.00"), splitShare: dec("500.00"))
        ], homeCurrency: "USD")
        #expect(budget.totalSpent == dec("500.00"))
    }

    @Test("LOCKED IN — a share larger than the bill, or negative, cannot distort the budget")
    func shareIsClamped() {
        #expect(spend("x", dec("100"), splitShare: dec("400")).budgetAmount == dec("100"))
        #expect(spend("x", dec("100"), splitShare: dec("-40")).budgetAmount == dec("100"))
        #expect(spend("x", dec("100"), splitShare: 0).budgetAmount == 0)
    }

    @Test("LOCKED IN — an empty month totals zero, not nil or a crash")
    func emptyMonth() {
        let summary = ExpenseSummaryCalculator.summarize([], homeCurrency: "USD")
        #expect(summary.totalSpent == 0)
        #expect(summary.totalIncome == 0)
        #expect(summary.transactionCount == 0)
        #expect(summary.categoryTotals.isEmpty)
    }

    @Test("LOCKED IN — a thousand small amounts sum exactly")
    func manySmallAmountsSumExactly() {
        let expenses = (0..<1000).map { spend("e\($0)", dec("0.07")) }
        #expect(ExpenseSummaryCalculator.summarize(expenses, homeCurrency: "USD").totalSpent == dec("70.00"))
    }

    /// FIXED — month totals no longer add unlike currencies together.
    ///
    /// `summarize` took a `homeCurrency` parameter and never read it. Every
    /// expense's raw `amount` was added regardless of currency, so a month
    /// holding ₹5,000 and $20 reported 5,020 — a number in no currency at
    /// all — on Home, in the category breakdown, in budget progress and on
    /// the widget. `Expense.resolvedHomeAmount(homeCurrency:)` did the right
    /// thing and had no callers anywhere in the app.
    ///
    /// The rule now: convert into the home currency using the data already
    /// stored on the expense, and never add two currencies.
    @Test("FIXED — a mixed-currency month converts instead of adding")
    func multiCurrencyTotalsConvert() {
        let expenses = [
            spend("home", dec("20.00"), currency: "USD"),
            spend("abroad", dec("5000.00"), currency: "INR",
                  amountHome: dec("60.00"), exchangeRate: dec("0.012"))
        ]

        let summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: "USD")

        #expect(summary.totalSpent == dec("80.00"))
        #expect(summary.currency == "USD")
        #expect(summary.isMultiCurrency)
        // The honest breakdown is always available, unconverted.
        #expect(summary.totalsByCurrency == ["USD": dec("20.00"), "INR": dec("5000.00")])
        #expect(!summary.hasUnconvertedSpending)
    }

    /// A foreign-only month used to take a single-currency shortcut and then
    /// display the raw foreign number with the profile's home-currency label.
    @Test("FIXED — a single foreign currency is never relabelled as home currency")
    func singleForeignCurrencyNeedsAConversion() {
        let expenses = [
            spend("a", dec("1200.00"), currency: "INR"),
            spend("b", dec("800.50"), currency: "INR")
        ]

        let summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: "USD")
        #expect(summary.totalSpent == .zero)
        #expect(summary.currency == "USD")
        #expect(summary.unconvertedTotalsByCurrency == ["INR": dec("2000.50")])
    }

    @Test("FIXED — a single foreign currency converts when home value exists")
    func singleForeignCurrencyConverts() {
        let summary = ExpenseSummaryCalculator.summarize(
            [spend("a", dec("5000.00"), currency: "INR", amountHome: dec("60.00"))],
            homeCurrency: "USD"
        )

        #expect(summary.totalSpent == dec("60.00"))
        #expect(summary.currency == "USD")
        #expect(summary.unconvertedTotalsByCurrency.isEmpty)
    }

    @Test("FIXED — currency codes are matched case-insensitively, not split into two buckets")
    func currencyCodesAreNormalized() {
        let summary = ExpenseSummaryCalculator.summarize(
            [spend("a", dec("10.00"), currency: "usd"), spend("b", dec("5.00"), currency: "USD")],
            homeCurrency: "USD"
        )

        #expect(!summary.isMultiCurrency)
        #expect(summary.totalSpent == dec("15.00"))
        #expect(summary.totalsByCurrency == ["USD": dec("15.00")])
    }

    /// The case the user chose: show the two currencies separately rather
    /// than inventing a figure.
    @Test("FIXED — foreign spending with no conversion data is reported separately, never folded in")
    func unconvertibleSpendingIsReportedNotGuessed() {
        let expenses = [
            spend("home", dec("20.00"), currency: "USD"),
            // No amountHome, no exchangeRate — nothing to convert with.
            spend("abroad", dec("5000.00"), currency: "INR")
        ]

        let summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: "USD")

        // NOT 5020 (the old bug) and NOT silently 20 with no explanation.
        #expect(summary.totalSpent == dec("20.00"))
        #expect(summary.hasUnconvertedSpending)
        #expect(summary.unconvertedTotalsByCurrency == ["INR": dec("5000.00")])
        #expect(summary.totalsByCurrency == ["USD": dec("20.00"), "INR": dec("5000.00")])
    }

    @Test("FIXED — a split share is converted by the same ratio, not at full value")
    func splitShareConvertsProportionally() {
        // A ₹2,000 dinner you fronted, your share ₹500, stored home value of
        // the WHOLE bill is $24. Your share is a quarter of it: $6.
        let dinner = spend(
            "dinner", dec("2000.00"), currency: "INR",
            splitShare: dec("500.00"), amountHome: dec("24.00")
        )

        #expect(dinner.budgetAmountInHome(homeCurrency: "USD") == dec("6.00"))

        let summary = ExpenseSummaryCalculator.summarize(
            [spend("home", dec("10.00"), currency: "USD"), dinner],
            homeCurrency: "USD"
        )
        #expect(summary.totalSpent == dec("16.00"))
    }

    @Test("FIXED — category totals follow the same rule as the headline")
    func categoryTotalsAreNeverMixedCurrency() {
        let expenses = [
            spend("a", dec("20.00"), currency: "USD", category: "food"),
            spend("b", dec("5000.00"), currency: "INR", category: "food", amountHome: dec("60.00"))
        ]

        let summary = ExpenseSummaryCalculator.summarize(expenses, homeCurrency: "USD")
        #expect(summary.categoryTotals["food"] == dec("80.00"))
    }

    @Test("FIXED — budget progress converts too, and reports what it could not count")
    func budgetProgressConverts() {
        let converted = BudgetSpendingCalculator.summarize(
            [
                spend("a", dec("20.00"), currency: "USD"),
                spend("b", dec("5000.00"), currency: "INR", amountHome: dec("60.00"))
            ],
            homeCurrency: "USD"
        )
        #expect(converted.totalSpent == dec("80.00"))
        #expect(converted.currency == "USD")
        #expect(!converted.hasUnconvertedSpending)

        let partial = BudgetSpendingCalculator.summarize(
            [
                spend("a", dec("20.00"), currency: "USD"),
                spend("b", dec("5000.00"), currency: "INR")
            ],
            homeCurrency: "USD"
        )
        #expect(partial.totalSpent == dec("20.00"))
        #expect(partial.unconvertedTotalsByCurrency == ["INR": dec("5000.00")])
    }

    @Test("FIXED — a foreign-only budget never counts raw money as home money")
    func singleCurrencyBudgetRequiresConversion() {
        let summary = BudgetSpendingCalculator.summarize(
            [spend("a", dec("1500.00"), currency: "INR")],
            homeCurrency: "USD"
        )
        #expect(summary.totalSpent == .zero)
        #expect(summary.currency == "USD")
        #expect(summary.unconvertedTotalsByCurrency == ["INR": dec("1500.00")])
    }

    @Test("FIXED — foreign income converts or remains an explicit foreign bucket")
    func foreignIncomeIsNeverRelabelled() {
        let summary = ExpenseSummaryCalculator.summarize(
            [
                spend("salary", dec("5000.00"), currency: "INR", type: .income, amountHome: dec("60.00")),
                spend("bonus", dec("3000.00"), currency: "INR", type: .income)
            ],
            homeCurrency: "USD"
        )

        #expect(summary.totalIncome == dec("60.00"))
        #expect(summary.incomeTotalsByCurrency == ["INR": dec("8000.00")])
        #expect(summary.unconvertedIncomeTotalsByCurrency == ["INR": dec("3000.00")])
        #expect(summary.hasUnconvertedIncome)
    }

    @Test("FIXED — an old cached summary without the currency fields still decodes")
    func legacySummaryDecodes() throws {
        // Written by a build that predates the multicurrency fields.
        let legacy = """
        {"categoryTotals":{"food":12.5},"totalSpent":12.5,"totalSpentHome":12.5,
         "totalIncome":0,"transactionCount":1}
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(MonthlySummary.self, from: legacy)
        #expect(decoded.totalSpent == dec("12.5"))
        #expect(decoded.currency == "USD")
        #expect(decoded.totalsByCurrency.isEmpty)
        #expect(!decoded.hasUnconvertedSpending)
        #expect(decoded.incomeTotalsByCurrency.isEmpty)
        #expect(!decoded.hasUnconvertedIncome)
    }

    @Test("LOCKED IN — home-amount resolution prefers stored, then rate, then refuses to guess")
    func homeAmountResolutionOrder() {
        // Explicit stored amount wins.
        #expect(spend("a", dec("100"), currency: "INR", amountHome: dec("1.20"), exchangeRate: dec("999"))
            .resolvedHomeAmount(homeCurrency: "USD") == dec("1.20"))
        // Then the stored rate.
        #expect(spend("b", dec("100"), currency: "INR", exchangeRate: dec("0.012"))
            .resolvedHomeAmount(homeCurrency: "USD") == dec("1.20"))
        // Same currency needs no conversion, and is case-insensitive.
        #expect(spend("c", dec("100"), currency: "usd")
            .resolvedHomeAmount(homeCurrency: "USD") == dec("100"))
        // No data: nil rather than a wrong number.
        #expect(spend("d", dec("100"), currency: "INR")
            .resolvedHomeAmount(homeCurrency: "USD") == nil)
        // A zero or negative rate is not usable.
        #expect(spend("e", dec("100"), currency: "INR", exchangeRate: 0)
            .resolvedHomeAmount(homeCurrency: "USD") == nil)
    }
}

// MARK: - Safe to spend

@Suite("Money: safe to spend")
struct CashflowMathTests {

    private func makeBill(_ amount: Decimal, dueDate: Date) -> UpcomingBill {
        UpcomingBill(
            recurringRuleId: "r1", dueDate: dueDate, amount: amount,
            currency: "USD", category: "bills", note: "rent"
        )
    }

    @Test("LOCKED IN — safe to spend is budget minus what is already spoken for")
    func verdictArithmetic() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.date(from: DateComponents(year: 2026, month: 7, day: 1))!
        let dueSoon = calendar.date(from: DateComponents(year: 2026, month: 7, day: 5))!

        let verdict = CashflowCalculator.verdict(
            profile: CashflowProfile(),
            budgetRemaining: dec("1000.00"),
            upcomingBills: [makeBill(dec("300.00"), dueDate: dueSoon)],
            goalDailyReserve: dec("10.00"),
            referenceDate: today,
            calendar: calendar
        )

        // Horizon is 1 Aug — 31 days out. Reserve = 10 × 31 = 310.
        #expect(verdict.daysToHorizon == 31)
        #expect(verdict.billsDue == dec("300.00"))
        #expect(verdict.goalReserve == dec("310.00"))
        #expect(verdict.safeTotal == dec("390.00"))
        // Receipts have to add back up to the answer.
        #expect(
            verdict.budgetRemaining + verdict.expectedIncome
                - verdict.billsDue - verdict.expectedPayments - verdict.goalReserve
                == verdict.safeTotal
        )
    }

    @Test("LOCKED IN — a bill due after the horizon is not counted against today")
    func billsBeyondHorizonExcluded() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.date(from: DateComponents(year: 2026, month: 7, day: 1))!
        let nextMonth = calendar.date(from: DateComponents(year: 2026, month: 8, day: 20))!

        let verdict = CashflowCalculator.verdict(
            profile: CashflowProfile(),
            budgetRemaining: dec("1000.00"),
            upcomingBills: [makeBill(dec("300.00"), dueDate: nextMonth)],
            goalDailyReserve: 0,
            referenceDate: today,
            calendar: calendar
        )

        #expect(verdict.billsDue == 0)
        #expect(verdict.safeTotal == dec("1000.00"))
    }

    @Test("LOCKED IN — being over budget reports a negative figure rather than clamping to zero")
    func overspentIsNegative() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.date(from: DateComponents(year: 2026, month: 7, day: 1))!

        let verdict = CashflowCalculator.verdict(
            profile: CashflowProfile(),
            budgetRemaining: dec("-50.00"),
            upcomingBills: [],
            goalDailyReserve: 0,
            referenceDate: today,
            calendar: calendar
        )

        #expect(verdict.safeTotal == dec("-50.00"))
        #expect(verdict.safePerDay < 0)
    }

    @Test("LOCKED IN — the per-day figure never divides by zero days")
    func perDayNeverDividesByZero() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // Last day of the month: the horizon is tomorrow.
        let lastDay = calendar.date(from: DateComponents(year: 2026, month: 7, day: 31))!

        let verdict = CashflowCalculator.verdict(
            profile: CashflowProfile(),
            budgetRemaining: dec("100.00"),
            upcomingBills: [],
            goalDailyReserve: 0,
            referenceDate: lastDay,
            calendar: calendar
        )

        #expect(verdict.daysToHorizon >= 1)
        #expect(verdict.safePerDay == dec("100.00") / Decimal(verdict.daysToHorizon))
    }
}
