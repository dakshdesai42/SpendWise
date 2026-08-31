import Foundation
import Testing
@testable import SpendWiseNativeCore

// SupportedCurrencies offers 55 currencies. Nine of them are not two-decimal,
// and every layer of the money path used to assume 2 anyway:
//
//   • JPY, KRW, VND, IDR, CLP, ISK have NO minor unit — ¥100.50 does not exist.
//   • KWD, BHD, OMR have THREE — and the write path rounded to 2, so the third
//     digit of every dinar amount was permanently destroyed on save.

@Suite("Currency minor units")
struct CurrencyMinorUnitTests {

    private func dec(_ s: String) -> Decimal { Decimal(string: s)! }

    // MARK: The table

    @Test("Zero-decimal currencies are known")
    func zeroDecimalCurrencies() {
        for code in ["JPY", "KRW", "VND", "IDR", "CLP", "ISK"] {
            #expect(SupportedCurrencies.minorUnitDigits(for: code) == 0, "\(code)")
            #expect(SupportedCurrencies.smallestUnit(for: code) == 1, "\(code)")
        }
    }

    @Test("Three-decimal currencies are known")
    func threeDecimalCurrencies() {
        for code in ["KWD", "BHD", "OMR"] {
            #expect(SupportedCurrencies.minorUnitDigits(for: code) == 3, "\(code)")
            #expect(SupportedCurrencies.smallestUnit(for: code) == dec("0.001"), "\(code)")
        }
    }

    @Test("Everything else, including unknown codes, is two")
    func defaultIsTwo() {
        for code in ["USD", "EUR", "GBP", "INR", "ZZZ", ""] {
            #expect(SupportedCurrencies.minorUnitDigits(for: code) == 2, "\(code)")
            #expect(SupportedCurrencies.smallestUnit(for: code) == dec("0.01"), "\(code)")
        }
    }

    @Test("Lookup is case-insensitive")
    func caseInsensitive() {
        #expect(SupportedCurrencies.minorUnitDigits(for: "jpy") == 0)
        #expect(SupportedCurrencies.minorUnitDigits(for: "kwd") == 3)
    }

    @Test("Every currency the picker offers has a defined precision")
    func everyOfferedCurrencyIsCovered() {
        for item in SupportedCurrencies.all {
            let digits = SupportedCurrencies.minorUnitDigits(for: item.code)
            #expect([0, 2, 3].contains(digits), "\(item.code) → \(digits)")
        }
    }

    // MARK: Equal split

    @Test("A yen bill splits into whole yen, never into sen")
    func yenSplitsIntoWholeUnits() {
        let splits = SplitExpense.equalSplit(
            amount: 1000, participants: ["a", "b", "c"], payer: "a", currencyCode: "JPY"
        )
        // 1000 / 3 → 333 each, remainder 1 to the payer.
        #expect(splits["b"] == 333)
        #expect(splits["c"] == 333)
        #expect(splits["a"] == 334)
        #expect(splits.values.reduce(0, +) == 1000)
        for (uid, share) in splits {
            #expect(share == SupportedCurrencies.round(share, currencyCode: "JPY"), "\(uid)")
        }
    }

    @Test("A dinar bill keeps its third decimal")
    func dinarKeepsThirdDecimal() {
        let splits = SplitExpense.equalSplit(
            amount: dec("10.000"), participants: ["a", "b", "c"], payer: "a", currencyCode: "KWD"
        )
        // 10 / 3 → 3.333 each, remainder 0.001 to the payer. Under the old
        // two-decimal rounding this was 3.33 each with 0.01 left over.
        #expect(splits["b"] == dec("3.333"))
        #expect(splits["c"] == dec("3.333"))
        #expect(splits["a"] == dec("3.334"))
        #expect(splits.values.reduce(0, +) == dec("10.000"))
    }

    @Test("Shares still sum exactly to the total, in every currency")
    func conservationHoldsAcrossCurrencies() {
        for code in ["USD", "JPY", "KWD", "INR", "ISK", "OMR"] {
            for people in 2...5 {
                let uids = (0..<people).map { "u\($0)" }
                let total = SupportedCurrencies.round(dec("100.007"), currencyCode: code)
                let splits = SplitExpense.equalSplit(
                    amount: total, participants: uids, payer: uids[0], currencyCode: code
                )
                let sum = splits.values.reduce(Decimal(0), +)
                #expect(sum == total, "\(code) over \(people): \(sum) != \(total)")
            }
        }
    }

    // MARK: Allocation and tolerance

    @Test("Weighted allocation rounds to payable units")
    func weightedAllocationRespectsMinorUnits() {
        let splits = SplitAllocationCalculator.allocate(
            amount: 100, weights: ["a": 1, "b": 2], payer: "a", currencyCode: "JPY"
        )
        #expect(splits?["b"] == 66)
        #expect(splits?.values.reduce(0, +) == 100)
    }

    @Test("Tolerance is one payable unit, not one cent")
    func toleranceScalesWithCurrency() {
        #expect(SplitAllocationCalculator.tolerance(for: "USD") == dec("0.01"))
        #expect(SplitAllocationCalculator.tolerance(for: "JPY") == 1)
        #expect(SplitAllocationCalculator.tolerance(for: "KWD") == dec("0.001"))
    }

    @Test("A yen split one yen short is tolerated, then settled onto the payer")
    func yenRemainderIsSettled() {
        let shares = ["a": Decimal(333), "b": Decimal(333), "c": Decimal(333)]
        #expect(SplitAllocationCalculator.isBalanced(total: 1000, assigned: shares, currencyCode: "JPY"))

        let stored = SplitAllocationCalculator.settled(
            total: 1000, assigned: shares, payer: "a", currencyCode: "JPY"
        )
        #expect(stored?["a"] == 334)
        #expect(stored?.values.reduce(0, +) == 1000)
    }

    @Test("A dollar split one yen short is NOT tolerated")
    func dollarToleranceStaysTight() {
        // The same 1-unit gap that is rounding dust in yen is a whole unit of
        // real money in dollars, and must be refused.
        let shares = ["a": Decimal(333), "b": Decimal(333), "c": Decimal(333)]
        #expect(!SplitAllocationCalculator.isBalanced(total: 1000, assigned: shares, currencyCode: "USD"))
    }

    // MARK: Balance dust

    @Test("Sub-yen dust never survives as a yen debt")
    func yenDustIsDropped() {
        let expense = SplitExpense(
            id: "e1", description: "x", amount: 1, currency: "JPY",
            paidBy: "a", participants: ["a", "b"],
            splitAmounts: ["a": 0, "b": dec("0.4")],
            createdBy: "a", settlementCurrency: "JPY", fxRateToSettlement: 1
        )
        let balances = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "a", expenses: [expense], settlements: []
        )
        // 0.4 yen is not a debt anyone can settle.
        #expect(balances["JPY"] == nil)
    }

    @Test("A real dinar debt below one cent is NOT dropped")
    func dinarDebtSurvivesTheOldFloor() {
        let expense = SplitExpense(
            id: "e1", description: "x", amount: dec("0.010"), currency: "KWD",
            paidBy: "a", participants: ["a", "b"],
            splitAmounts: ["a": 0, "b": dec("0.005")],
            createdBy: "a", settlementCurrency: "KWD", fxRateToSettlement: 1
        )
        let balances = SplitBalanceCalculator.balancesByCurrency(
            currentUid: "a", expenses: [expense], settlements: []
        )
        // 0.005 KWD is five fils — real money, and the old 0.01 floor erased it.
        #expect(balances["KWD"]?["b"] == dec("0.005"))
    }

    // MARK: Formatting

    @Test("Yen renders without decimals; dinar renders with three")
    func formatterUsesMinorUnits() {
        let yen = CurrencyFormatter.format(1200, currencyCode: "JPY")
        #expect(!yen.contains("."), "expected no decimals, got \(yen)")

        let dinar = CurrencyFormatter.format(dec("1.234"), currencyCode: "KWD")
        #expect(dinar.contains("234"), "expected the third decimal, got \(dinar)")

        let dollars = CurrencyFormatter.format(dec("1.5"), currencyCode: "USD")
        #expect(dollars.contains("1.50"), "expected two decimals, got \(dollars)")
    }
}
