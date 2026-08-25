import Foundation

// MARK: - SplitBalanceCalculator
//
// Pure math over shared expenses + settlements. Balances are always derived
// (never stored) so they can't drift — same approach as the web app.
//
// Sign convention everywhere: positive = the other person owes the current
// user; negative = the current user owes them.

public enum SplitBalanceCalculator {
    /// Net balance per counterpart UID, separated by SETTLEMENT CURRENCY.
    /// Each expense/settlement is converted into its own settlement currency
    /// with its frozen rate, then summed within that currency's bucket. We
    /// never sum across currencies (that needs a live cross-rate), so balances
    /// stay per-currency — exactly how Splitwise surfaces multicurrency.
    ///
    /// Defense in depth: rules validate the top-level amount but can't iterate
    /// `splitAmounts`, so a tampered client could store negative shares to
    /// forge "you owe me". Negative values are clamped to zero before
    /// conversion — they never move money.
    public static func balancesByCurrency(
        currentUid: String,
        expenses: [SplitExpense],
        settlements: [SplitSettlement]
    ) -> [String: [String: Decimal]] {
        var byCurrency: [String: [String: Decimal]] = [:]

        for expense in expenses {
            let currency = expense.resolvedSettlementCurrency
            let rate = expense.resolvedRate
            if expense.paidBy == currentUid {
                for uid in expense.participants where uid != currentUid {
                    let share = max(expense.splitAmounts[uid] ?? 0, 0) * rate
                    byCurrency[currency, default: [:]][uid, default: 0] += share
                }
            } else if expense.participants.contains(currentUid) {
                let myShare = max(expense.splitAmounts[currentUid] ?? 0, 0) * rate
                byCurrency[currency, default: [:]][expense.paidBy, default: 0] -= myShare
            }
        }

        for settlement in settlements {
            let currency = settlement.resolvedSettlementCurrency
            let amount = max(settlement.amount, 0) * settlement.resolvedRate
            if settlement.fromUid == currentUid {
                byCurrency[currency, default: [:]][settlement.toUid, default: 0] += amount
            } else if settlement.toUid == currentUid {
                byCurrency[currency, default: [:]][settlement.fromUid, default: 0] -= amount
            }
        }

        // Drop per-currency dust from rounding.
        //
        // The floor is ONE SMALLEST PAYABLE UNIT of that bucket's currency,
        // not a hardcoded 0.01. For yen the smallest real debt is ¥1, so a
        // 0.01 floor kept sub-yen conversion dust alive forever and a
        // "settled" group never quite settled; for dinar, whose minor unit is
        // 0.001, a 0.01 floor silently erased debts up to ten times the
        // smallest amount someone can actually owe.
        var cleaned: [String: [String: Decimal]] = [:]
        for (currency, map) in byCurrency {
            let floor = SupportedCurrencies.smallestUnit(for: currency)
            let filtered = map.filter { abs($0.value) >= floor }
            if !filtered.isEmpty { cleaned[currency] = filtered }
        }
        return cleaned
    }

    /// Single-currency net map (sums across currency buckets).
    ///
    /// ⚠️ ONLY correct when the ledger uses ONE settlement currency — a
    /// group, or a single-currency account. Handed a mixed ledger it adds
    /// ₹500 to $50 and returns 550, a number in no currency at all.
    ///
    /// Nothing in the app calls this: every balance surface uses
    /// `balancesByCurrency`, which keeps the buckets apart. It is kept for
    /// tests and for callers that have already established there is one
    /// currency in play. If you are not certain of that, you want
    /// `balancesByCurrency`.
    public static func balances(
        currentUid: String,
        expenses: [SplitExpense],
        settlements: [SplitSettlement]
    ) -> [String: Decimal] {
        let byCurrency = balancesByCurrency(
            currentUid: currentUid,
            expenses: expenses,
            settlements: settlements
        )
        var net: [String: Decimal] = [:]
        for (_, map) in byCurrency {
            for (uid, value) in map { net[uid, default: 0] += value }
        }
        // Single-currency by contract (see the warning above), so the floor is
        // that currency's — resolved from the one bucket in play.
        let floor = byCurrency.keys.first.map(SupportedCurrencies.smallestUnit(for:))
            ?? Decimal(string: "0.01")!
        return net.filter { abs($0.value) >= floor }
    }

    /// Sum of everything owed TO the current user (positive balances).
    public static func totalOwedToYou(_ balances: [String: Decimal]) -> Decimal {
        balances.values.filter { $0 > 0 }.reduce(0, +)
    }

    /// Sum of everything the current user owes (absolute value of negatives).
    public static func totalYouOwe(_ balances: [String: Decimal]) -> Decimal {
        balances.values.filter { $0 < 0 }.reduce(0) { $0 + (-$1) }
    }
}

// MARK: - SettlementSuggestion
//
// Greedy debt simplification: repeatedly match the largest debtor with the
// largest creditor. Produces at most (people - 1) transfers, which is what
// users recognize from Splitwise's "settle up" screen.

public struct SuggestedTransfer: Equatable, Sendable {
    public let fromUid: String
    public let toUid: String
    public let amount: Decimal
    /// Currency the transfer settles in. Empty = legacy/unknown → callers fall
    /// back to the screen's currency.
    public let currency: String

    public init(fromUid: String, toUid: String, amount: Decimal, currency: String = "") {
        self.fromUid = fromUid
        self.toUid = toUid
        self.amount = amount
        self.currency = currency
    }
}

public enum SettlementSuggestionCalculator {
    /// Minimal-ish transfer set settling a web of net positions, all in ONE
    /// currency. `netPositions`: UID → overall net (positive = is owed money).
    /// Positions must sum to ~zero (they do by construction from balances).
    /// Debt simplification is only meaningful within a single currency, so
    /// callers run this once per settlement currency and pass `currency` to
    /// stamp the resulting transfers.
    /// GUARANTEED-FEWEST payment plan (for any realistic roster).
    ///
    /// The minimum number of payments has a closed form: split the people
    /// into as many disjoint "pockets" as possible — subsets whose nets sum
    /// to zero on their own — and each pocket of k people settles with k−1
    /// payments. Minimum = people − (max pockets). Finding that split is
    /// NP-hard in general, but groups cap at 10 members, so an exact
    /// subset-DP over bitmasks is microseconds. Rosters beyond
    /// `maxExactPartitionSize` (or ledgers whose dust defeats the exact
    /// zero test) fall back to the consolidation heuristic, which is
    /// within-one-of-optimal in practice and ≤ (people − 1) always.
    ///
    /// Inside each pocket, payments are ROUTED with the consolidation
    /// matcher: exact twins first (one payment retires two people), then
    /// the smallest open position cleared IN FULL against the largest on
    /// the opposite side — so small players always finish with a single
    /// transaction and only the biggest positions ever split.
    ///
    /// Fully deterministic (canonical ordering + fixed tie-breaks): every
    /// device derives the identical plan from the same ledger, which
    /// matters because settles are recorded against the displayed rows.
    public static func suggestTransfers(
        netPositions: [String: Decimal],
        currency: String = ""
    ) -> [SuggestedTransfer] {
        // Canonical position list: magnitude descending, uid tiebreak.
        //
        // The admission threshold MUST match `settlementDust` used by
        // `matchWithinPocket` below. It was 0.005 here and 0.01 there, so a
        // position between the two was admitted to the plan and then pruned on
        // the matcher's first pass — it appeared in the ledger as an open
        // position that settle-up would never offer a payment for. Sub-penny,
        // but a threshold mismatch is the kind of thing that turns into a real
        // bug the moment one of the two numbers is tuned.
        let dust = Self.settlementDust(for: currency)
        var positions = netPositions
            .filter { abs($0.value) >= dust }
            .map { (uid: $0.key, net: $0.value) }
        positions.sort {
            let l = abs(($0.net as NSDecimalNumber).doubleValue)
            let r = abs(($1.net as NSDecimalNumber).doubleValue)
            return l == r ? $0.uid < $1.uid : l > r
        }
        guard positions.count > 1 else { return [] }

        if positions.count <= maxExactPartitionSize,
           let pockets = optimalZeroSumPockets(positions, currency: currency) {
            var transfers: [SuggestedTransfer] = []
            for pocket in pockets {
                transfers.append(contentsOf: matchWithinPocket(pocket, currency: currency))
            }
            return transfers
        }
        return matchWithinPocket(positions, currency: currency)
    }

    /// Exact search is O(3^n); 14 positions ≈ 4.8M submask steps — instant,
    /// and far above the 10-member group cap. Beyond this, fall back.
    private static let maxExactPartitionSize = 14

    /// The single dust threshold for settlement planning: a position smaller
    /// than one payable unit is not worth a payment. Used both to admit
    /// positions into the plan and to retire them inside the matcher, so a
    /// position can never be admitted by one test and discarded by the other.
    ///
    /// Currency-scaled: one penny for dollars, one YEN for yen (a ¥0.5
    /// position is not a payment anyone can make), one fils for dinar.
    /// A flat 0.01 admitted sub-yen positions that no payment could clear,
    /// leaving a group permanently one phantom transfer from settled.
    static func settlementDust(for currency: String) -> Decimal {
        SupportedCurrencies.smallestUnit(for: currency)
    }

    /// Maximum partition of the positions into zero-sum pockets, or nil if
    /// no full partition exists under the exact cent test (rounding dust) —
    /// callers then use the tolerant heuristic on the whole set.
    private static func optimalZeroSumPockets(
        _ positions: [(uid: String, net: Decimal)],
        currency: String
    ) -> [[(uid: String, net: Decimal)]]? {
        let count = positions.count
        // Integer minor units, so the zero-sum test is exact. The scale is the
        // CURRENCY's, not a hardcoded 100: scaling yen by 100 invented two
        // digits of precision that do not exist, and scaling dinar by 100
        // discarded the third digit that does — in both cases the "exact"
        // subset-sum test was run on the wrong numbers.
        let scale = NSDecimalNumber(
            decimal: pow(Decimal(10), SupportedCurrencies.minorUnitDigits(for: currency))
        ).doubleValue
        let cents = positions.map { Int((($0.net as NSDecimalNumber).doubleValue * scale).rounded()) }
        let full = (1 << count) - 1

        // Subset sums, built incrementally from each mask minus its lowest bit.
        var sum = [Int](repeating: 0, count: full + 1)
        for mask in 1...full {
            let low = mask.trailingZeroBitCount
            sum[mask] = sum[mask & (mask - 1)] + cents[low]
        }

        // best[mask] = max zero-sum pockets exactly covering `mask`.
        // Anchoring every candidate pocket on the mask's lowest bit makes
        // this a partition (each person in exactly one pocket) and keeps the
        // enumeration deterministic; first maximum found wins ties.
        var best = [Int](repeating: -1, count: full + 1)
        var choice = [Int](repeating: 0, count: full + 1)
        best[0] = 0
        for mask in 1...full {
            let lowBit = 1 << mask.trailingZeroBitCount
            var sub = mask
            while sub > 0 {
                if sub & lowBit != 0, sum[sub] == 0, best[mask ^ sub] >= 0 {
                    let candidate = best[mask ^ sub] + 1
                    if candidate > best[mask] {
                        best[mask] = candidate
                        choice[mask] = sub
                    }
                }
                sub = (sub - 1) & mask
            }
        }
        guard best[full] > 0 else { return nil }

        var pockets: [[(uid: String, net: Decimal)]] = []
        var mask = full
        while mask != 0 {
            let sub = choice[mask]
            var pocket: [(uid: String, net: Decimal)] = []
            for index in 0..<count where sub & (1 << index) != 0 {
                pocket.append(positions[index])
            }
            pockets.append(pocket)
            mask ^= sub
        }
        return pockets
    }

    /// Consolidation matcher for one zero-sum(±dust) set of positions:
    /// exact twins first, then smallest-in-full-against-largest. Retires at
    /// least one person per payment → ≤ (people − 1) payments.
    private static func matchWithinPocket(
        _ positions: [(uid: String, net: Decimal)],
        currency: String
    ) -> [SuggestedTransfer] {
        let penny = Self.settlementDust(for: currency)
        var creditors = positions.filter { $0.net > 0 }
            .map { (uid: $0.uid, remaining: $0.net) }
        var debtors = positions.filter { $0.net < 0 }
            .map { (uid: $0.uid, remaining: -$0.net) }

        func sortDescending(_ pool: inout [(uid: String, remaining: Decimal)]) {
            pool.sort { $0.remaining == $1.remaining ? $0.uid < $1.uid : $0.remaining > $1.remaining }
        }

        var transfers: [SuggestedTransfer] = []
        while true {
            creditors.removeAll { $0.remaining < penny }
            debtors.removeAll { $0.remaining < penny }
            guard !creditors.isEmpty, !debtors.isEmpty else { break }
            sortDescending(&creditors)
            sortDescending(&debtors)

            // Phase 1 — exact twins (within a rounding penny).
            var matchedTwin = false
            twinScan: for debtorIndex in debtors.indices {
                for creditorIndex in creditors.indices {
                    let difference = debtors[debtorIndex].remaining - creditors[creditorIndex].remaining
                    if abs(difference) < penny {
                        // NEVER ASK FOR MORE THAN IS OWED. The two sides can
                        // differ by up to a penny of rounding dust and still
                        // be "twins"; paying the debtor's figure meant
                        // suggesting 10.009 against a 10.00 debt. Take the
                        // smaller of the two: the payer is never overcharged,
                        // and the sub-penny remainder falls below the dust
                        // threshold every balance surface already applies.
                        let amount = min(
                            debtors[debtorIndex].remaining,
                            creditors[creditorIndex].remaining
                        )
                        transfers.append(SuggestedTransfer(
                            fromUid: debtors[debtorIndex].uid,
                            toUid: creditors[creditorIndex].uid,
                            amount: amount,
                            currency: currency
                        ))
                        creditors.remove(at: creditorIndex)
                        debtors.remove(at: debtorIndex)
                        matchedTwin = true
                        break twinScan
                    }
                }
            }
            if matchedTwin { continue }

            // Phase 2 — the smallest open position clears in full against
            // the largest position on the opposite side.
            let smallestDebtor = debtors[debtors.count - 1]
            let smallestCreditor = creditors[creditors.count - 1]
            if smallestDebtor.remaining <= smallestCreditor.remaining {
                transfers.append(SuggestedTransfer(
                    fromUid: smallestDebtor.uid,
                    toUid: creditors[0].uid,
                    amount: smallestDebtor.remaining,
                    currency: currency
                ))
                creditors[0].remaining -= smallestDebtor.remaining
                debtors.removeLast()
            } else {
                transfers.append(SuggestedTransfer(
                    fromUid: debtors[0].uid,
                    toUid: smallestCreditor.uid,
                    amount: smallestCreditor.remaining,
                    currency: currency
                ))
                debtors[0].remaining -= smallestCreditor.remaining
                creditors.removeLast()
            }
        }
        return transfers
    }
}
