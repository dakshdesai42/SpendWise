import Foundation

// MARK: - Split methods
//
// How a shared expense is divided between participants. `equally` is the v1
// behavior; the other methods resolve to per-person `splitAmounts` before the
// expense is saved, so the schema (and every balance calculator downstream)
// is untouched.

public enum SplitMethod: String, CaseIterable, Identifiable, Sendable {
    /// Everyone owes the same share (rounding remainder to the payer).
    case equally
    /// Each person owes an exact entered amount; amounts must sum to the total.
    case amounts
    /// Each person owes a percentage; percentages must sum to 100.
    case percentages
    /// Each person carries N shares ("2x for the couple, 1x each for the rest").
    case shares

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .equally: return "Equally"
        case .amounts: return "Amounts"
        case .percentages: return "Percent"
        case .shares: return "Shares"
        }
    }
}

// MARK: - SplitAllocationCalculator
//
// Pure math for turning method inputs into per-person amounts. Mirrors
// `SplitExpense.equalSplit`'s rounding contract: every share is rounded DOWN
// to 2 decimal places and the remainder goes to the payer, so shares always
// sum exactly to the total — no drifting paise in the ledger.

public enum SplitAllocationCalculator {
    /// Tolerance for user-entered sums (exact amounts, percentages).
    public static let tolerance = Decimal(string: "0.01")!

    /// Distributes `amount` proportionally to `weights`. Returns nil when the
    /// weights can't produce a valid allocation (empty, negative, or all zero).
    /// Zero-weight participants are kept with a 0 share so they stay on the
    /// expense without owing anything.
    public static func allocate(
        amount: Decimal,
        weights: [String: Decimal],
        payer: String
    ) -> [String: Decimal]? {
        guard amount > 0, !weights.isEmpty else { return nil }
        guard weights.values.allSatisfy({ $0 >= 0 }) else { return nil }
        let totalWeight = weights.values.reduce(Decimal(0), +)
        guard totalWeight > 0 else { return nil }

        var splits: [String: Decimal] = [:]
        var distributed = Decimal(0)
        // Deterministic iteration so the same inputs always allocate the
        // remainder identically.
        for uid in weights.keys.sorted() {
            let weight = weights[uid] ?? 0
            var raw = amount * weight / totalWeight
            var rounded = Decimal()
            NSDecimalRound(&rounded, &raw, 2, .down)
            splits[uid] = rounded
            distributed += rounded
        }

        let remainder = amount - distributed
        if remainder != 0 {
            let target = weights.keys.contains(payer) ? payer : weights.keys.sorted()[0]
            splits[target, default: 0] += remainder
        }
        return splits
    }

    /// Percentage-based allocation. Returns nil unless the percentages sum to
    /// 100 (within tolerance) — partial percentages would silently drop money.
    public static func fromPercentages(
        amount: Decimal,
        percentages: [String: Decimal],
        payer: String
    ) -> [String: Decimal]? {
        let total = percentages.values.reduce(Decimal(0), +)
        guard abs(total - 100) <= tolerance else { return nil }
        return allocate(amount: amount, weights: percentages, payer: payer)
    }

    /// Share-count allocation ("2 shares for Maya, 1 for everyone else").
    public static func fromShares(
        amount: Decimal,
        shares: [String: Int],
        payer: String
    ) -> [String: Decimal]? {
        guard shares.values.allSatisfy({ $0 >= 0 }) else { return nil }
        let weights = shares.mapValues { Decimal($0) }
        return allocate(amount: amount, weights: weights, payer: payer)
    }

    /// For exact-amount entry: how much of `total` is still unassigned.
    /// Positive = left to assign, negative = over-assigned, zero (within
    /// tolerance) = valid.
    public static func remainingAmount(total: Decimal, assigned: [String: Decimal]) -> Decimal {
        total - assigned.values.reduce(Decimal(0), +)
    }

    /// Whether an exact-amount assignment is submittable.
    public static func isBalanced(total: Decimal, assigned: [String: Decimal]) -> Bool {
        guard assigned.values.allSatisfy({ $0 >= 0 }) else { return false }
        return abs(remainingAmount(total: total, assigned: assigned)) <= tolerance
    }
}
