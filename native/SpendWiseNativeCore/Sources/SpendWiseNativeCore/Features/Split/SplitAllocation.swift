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
    /// Tolerance for user-entered PERCENTAGES. Percentage points, not money,
    /// so this one is genuinely currency-independent.
    public static let percentageTolerance = Decimal(string: "0.01")!

    /// Tolerance for user-entered money sums: one smallest payable unit of
    /// the currency in play. It exists so a human typing thirds (33.33 × 3
    /// for 100.00) is not blocked over a rounding penny.
    ///
    /// This used to be a hardcoded `0.01` for every currency, which is a
    /// hundred times too tight for yen — where the smallest real remainder is
    /// ¥1 — and ten times too loose for dinar.
    public static func tolerance(for currencyCode: String) -> Decimal {
        SupportedCurrencies.smallestUnit(for: currencyCode)
    }

    /// Deprecated shim kept out on purpose: there is no correct
    /// currency-independent money tolerance, so callers must say which
    /// currency they mean.
    @available(*, unavailable, message: "Use tolerance(for:) — a money tolerance depends on the currency's minor unit")
    public static var tolerance: Decimal { fatalError() }

    /// Distributes `amount` proportionally to `weights`. Returns nil when the
    /// weights can't produce a valid allocation (empty, negative, or all zero).
    /// Zero-weight participants are kept with a 0 share so they stay on the
    /// expense without owing anything.
    ///
    /// Shares are rounded DOWN to the currency's smallest payable unit and the
    /// remainder goes to the payer, so shares always sum exactly to the total
    /// and every share is an amount that can actually be handed over. Rounding
    /// to two places regardless of currency produced ¥33.33 shares of a ¥100
    /// bill — a number nobody can pay.
    public static func allocate(
        amount: Decimal,
        weights: [String: Decimal],
        payer: String,
        currencyCode: String
    ) -> [String: Decimal]? {
        guard amount > 0, !weights.isEmpty else { return nil }
        guard weights.values.allSatisfy({ $0 >= 0 }) else { return nil }
        let totalWeight = weights.values.reduce(Decimal(0), +)
        guard totalWeight > 0 else { return nil }

        let digits = SupportedCurrencies.minorUnitDigits(for: currencyCode)
        var splits: [String: Decimal] = [:]
        var distributed = Decimal(0)
        // Deterministic iteration so the same inputs always allocate the
        // remainder identically.
        for uid in weights.keys.sorted() {
            let weight = weights[uid] ?? 0
            var raw = amount * weight / totalWeight
            var rounded = Decimal()
            NSDecimalRound(&rounded, &raw, digits, .down)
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
        payer: String,
        currencyCode: String
    ) -> [String: Decimal]? {
        let total = percentages.values.reduce(Decimal(0), +)
        guard abs(total - 100) <= percentageTolerance else { return nil }
        return allocate(
            amount: amount, weights: percentages, payer: payer, currencyCode: currencyCode
        )
    }

    /// Share-count allocation ("2 shares for Maya, 1 for everyone else").
    public static func fromShares(
        amount: Decimal,
        shares: [String: Int],
        payer: String,
        currencyCode: String
    ) -> [String: Decimal]? {
        guard shares.values.allSatisfy({ $0 >= 0 }) else { return nil }
        let weights = shares.mapValues { Decimal($0) }
        return allocate(
            amount: amount, weights: weights, payer: payer, currencyCode: currencyCode
        )
    }

    /// For exact-amount entry: how much of `total` is still unassigned.
    /// Positive = left to assign, negative = over-assigned, zero (within
    /// tolerance) = valid.
    public static func remainingAmount(total: Decimal, assigned: [String: Decimal]) -> Decimal {
        total - assigned.values.reduce(Decimal(0), +)
    }

    /// Whether an exact-amount assignment is submittable.
    ///
    /// It is NOT permission to store a bill whose shares don't add up — run
    /// `settled(total:assigned:payer:currencyCode:)` before saving, which
    /// closes the gap.
    public static func isBalanced(
        total: Decimal,
        assigned: [String: Decimal],
        currencyCode: String
    ) -> Bool {
        guard assigned.values.allSatisfy({ $0 >= 0 }) else { return false }
        return abs(remainingAmount(total: total, assigned: assigned)) <= tolerance(for: currencyCode)
    }

    /// The assignment as it should be STORED: the tolerated remainder pushed
    /// onto the payer so the shares sum to the total exactly.
    ///
    /// Every other split method (equal, weighted, percentages, shares) already
    /// gives its rounding remainder to the payer. Manual entry did not, so
    /// three people typing 33.33 for a 100.00 bill stored 99.99 and a penny
    /// left the ledger — accepted by the client's tolerance and by the
    /// server's, so nothing ever flagged it.
    ///
    /// Returns nil when the assignment is not balanced at all (over-assigned,
    /// negative, or more than one payable unit short) — that is a validation
    /// failure, not a rounding remainder, and the caller should refuse it.
    public static func settled(
        total: Decimal,
        assigned: [String: Decimal],
        payer: String,
        currencyCode: String
    ) -> [String: Decimal]? {
        guard isBalanced(total: total, assigned: assigned, currencyCode: currencyCode) else {
            return nil
        }

        let remainder = remainingAmount(total: total, assigned: assigned)
        guard remainder != 0 else { return assigned }

        // The payer absorbs it, exactly as in `allocate`. If the payer isn't
        // on the bill, the first participant by uid does — deterministic, so
        // two devices building the same bill agree.
        guard let target = assigned.keys.contains(payer) ? payer : assigned.keys.sorted().first else {
            return assigned
        }
        var settled = assigned
        settled[target, default: 0] += remainder
        return settled
    }
}
