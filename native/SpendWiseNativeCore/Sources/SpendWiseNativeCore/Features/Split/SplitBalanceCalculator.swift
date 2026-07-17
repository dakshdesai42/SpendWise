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
        var cleaned: [String: [String: Decimal]] = [:]
        for (currency, map) in byCurrency {
            let filtered = map.filter { abs(($0.value as NSDecimalNumber).doubleValue) >= 0.01 }
            if !filtered.isEmpty { cleaned[currency] = filtered }
        }
        return cleaned
    }

    /// Single-currency net map (sums across currency buckets). Correct when a
    /// ledger uses one settlement currency — e.g. a group, or a single-currency
    /// account. For mixed-currency rollups use `balancesByCurrency` instead.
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
        return net.filter { abs(($0.value as NSDecimalNumber).doubleValue) >= 0.01 }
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
    public static func suggestTransfers(
        netPositions: [String: Decimal],
        currency: String = ""
    ) -> [SuggestedTransfer] {
        var creditors = netPositions.filter { $0.value > 0 }
            .sorted { $0.value > $1.value }
            .map { (uid: $0.key, remaining: $0.value) }
        var debtors = netPositions.filter { $0.value < 0 }
            .sorted { $0.value < $1.value }
            .map { (uid: $0.key, remaining: -$0.value) }

        var transfers: [SuggestedTransfer] = []
        var creditorIndex = 0
        var debtorIndex = 0

        while creditorIndex < creditors.count, debtorIndex < debtors.count {
            let payment = min(creditors[creditorIndex].remaining, debtors[debtorIndex].remaining)
            if payment > 0 {
                transfers.append(SuggestedTransfer(
                    fromUid: debtors[debtorIndex].uid,
                    toUid: creditors[creditorIndex].uid,
                    amount: payment,
                    currency: currency
                ))
            }
            creditors[creditorIndex].remaining -= payment
            debtors[debtorIndex].remaining -= payment
            if creditors[creditorIndex].remaining <= 0 { creditorIndex += 1 }
            if debtors[debtorIndex].remaining <= 0 { debtorIndex += 1 }
        }
        return transfers
    }
}
