import Foundation
import Testing
@testable import SpendWiseNativeCore

/// Unequal splits: percentages, share counts, and exact amounts all resolve
/// to per-person `splitAmounts` that sum EXACTLY to the total, with the
/// rounding remainder going to the payer (same contract as `equalSplit`).
struct SplitAllocationCalculatorTests {

    // MARK: - Weighted allocation

    @Test
    func weightedAllocationSumsExactlyToTotal() {
        let splits = SplitAllocationCalculator.allocate(
            amount: 100,
            weights: ["a": 1, "b": 1, "c": 1],
            payer: "a"
        , currencyCode: "USD")
        #expect(splits != nil)
        let total = splits!.values.reduce(Decimal(0), +)
        #expect(total == 100)
    }

    @Test
    func roundingRemainderGoesToPayer() {
        // 100 / 3 = 33.33… → non-payers get 33.33, payer absorbs 33.34.
        let splits = SplitAllocationCalculator.allocate(
            amount: 100,
            weights: ["payer": 1, "b": 1, "c": 1],
            payer: "payer"
        , currencyCode: "USD")!
        #expect(splits["b"] == Decimal(string: "33.33"))
        #expect(splits["c"] == Decimal(string: "33.33"))
        #expect(splits["payer"] == Decimal(string: "33.34"))
    }

    @Test
    func remainderFallsBackToFirstParticipantWhenPayerNotWeighted() {
        let splits = SplitAllocationCalculator.allocate(
            amount: 100,
            weights: ["b": 1, "c": 1, "d": 1],
            payer: "outsider"
        , currencyCode: "USD")!
        let total = splits.values.reduce(Decimal(0), +)
        #expect(total == 100)
        #expect(splits["b"] == Decimal(string: "33.34"))
    }

    @Test
    func zeroWeightParticipantStaysWithZeroShare() {
        let splits = SplitAllocationCalculator.allocate(
            amount: 60,
            weights: ["a": 1, "b": 1, "c": 0],
            payer: "a"
        , currencyCode: "USD")!
        #expect(splits["c"] == 0)
        #expect(splits["a"] == 30)
        #expect(splits["b"] == 30)
    }

    @Test
    func allocationRejectsInvalidWeights() {
        #expect(SplitAllocationCalculator.allocate(amount: 100, weights: [:], payer: "a", currencyCode: "USD") == nil)
        #expect(SplitAllocationCalculator.allocate(amount: 100, weights: ["a": 0, "b": 0], payer: "a", currencyCode: "USD") == nil)
        #expect(SplitAllocationCalculator.allocate(amount: 100, weights: ["a": -1, "b": 2], payer: "a", currencyCode: "USD") == nil)
        #expect(SplitAllocationCalculator.allocate(amount: 0, weights: ["a": 1], payer: "a", currencyCode: "USD") == nil)
    }

    // MARK: - Percentages

    @Test
    func percentagesMustSumToOneHundred() {
        #expect(SplitAllocationCalculator.fromPercentages(
            amount: 100, percentages: ["a": 60, "b": 30], payer: "a"
        , currencyCode: "USD") == nil)
        #expect(SplitAllocationCalculator.fromPercentages(
            amount: 100, percentages: ["a": 60, "b": 50], payer: "a"
        , currencyCode: "USD") == nil)
    }

    @Test
    func percentagesAllocateProportionally() {
        let splits = SplitAllocationCalculator.fromPercentages(
            amount: 200,
            percentages: ["a": 70, "b": 30],
            payer: "a"
        , currencyCode: "USD")!
        #expect(splits["a"] == 140)
        #expect(splits["b"] == 60)
    }

    @Test
    func fractionalPercentagesStillSumExactly() {
        let splits = SplitAllocationCalculator.fromPercentages(
            amount: Decimal(string: "99.99")!,
            percentages: ["payer": Decimal(string: "33.33")!, "b": Decimal(string: "33.33")!, "c": Decimal(string: "33.34")!],
            payer: "payer"
        , currencyCode: "USD")!
        let total = splits.values.reduce(Decimal(0), +)
        #expect(total == Decimal(string: "99.99")!)
    }

    // MARK: - Shares

    @Test
    func sharesAllocateByCount() {
        // Rent 3000: couple carries 2 shares, single roommate 1 share.
        let splits = SplitAllocationCalculator.fromShares(
            amount: 3000,
            shares: ["couple": 2, "single": 1],
            payer: "couple"
        , currencyCode: "USD")!
        #expect(splits["couple"] == 2000)
        #expect(splits["single"] == 1000)
    }

    @Test
    func sharesRejectNegativeCounts() {
        #expect(SplitAllocationCalculator.fromShares(
            amount: 100, shares: ["a": -1, "b": 2], payer: "a"
        , currencyCode: "USD") == nil)
    }

    // MARK: - Exact amounts

    @Test
    func remainingAmountTracksAssignment() {
        let remaining = SplitAllocationCalculator.remainingAmount(
            total: 100, assigned: ["a": 40, "b": 35]
        )
        #expect(remaining == 25)
    }

    @Test
    func balancedRequiresFullAssignmentAndNoNegatives() {
        #expect(SplitAllocationCalculator.isBalanced(total: 100, assigned: ["a": 60, "b": 40], currencyCode: "USD"))
        #expect(!SplitAllocationCalculator.isBalanced(total: 100, assigned: ["a": 60, "b": 30], currencyCode: "USD"))
        #expect(!SplitAllocationCalculator.isBalanced(total: 100, assigned: ["a": 110, "b": -10], currencyCode: "USD"))
    }

    @Test
    func balancedToleratesSubCentEntryNoise() {
        #expect(SplitAllocationCalculator.isBalanced(
            total: Decimal(string: "100.00")!,
            assigned: ["a": Decimal(string: "33.33")!, "b": Decimal(string: "33.33")!, "c": Decimal(string: "33.34")!]
        , currencyCode: "USD"))
    }
}
