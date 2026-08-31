import Foundation

// MARK: - MonthlySummary
//
// One month's spending, summarised.
//
// MULTICURRENCY, and why this type has more fields than it looks like it
// needs: until 2026-07 every total here was a raw sum of `amount` across all
// currencies. A month holding ₹5,000 and $20 reported 5,020 — a number in no
// currency at all — on Home, in budgets and on the widget.
//
// The rule now is: NEVER add two currencies together. Either everything is
// converted into one currency, or the currencies are reported separately for
// the UI to show separately. `totalsByCurrency` is the honest source of
// truth; `totalSpent` is a headline figure that only means anything
// alongside `currency`.

public struct MonthlySummary: Equatable, Codable {
    public var categoryTotals: [String: Decimal]

    /// The headline figure, denominated in `currency`.
    ///
    /// Always converted into the user's home currency, EXCLUDING anything in
    /// `unconvertedTotalsByCurrency`.
    public var totalSpent: Decimal

    /// Historical alias for `totalSpent`, kept so existing call sites keep
    /// compiling. Prefer `totalSpent` read together with `currency`.
    public var totalSpentHome: Decimal

    public var totalIncome: Decimal
    public var transactionCount: Int

    /// What `totalSpent`, `totalSpentHome`, `totalIncome` and
    /// `categoryTotals` are denominated in.
    public var currency: String

    /// Raw spending per currency, with NO conversion applied — always exact
    /// and always safe to display: `["USD": 20, "INR": 5000]`.
    public var totalsByCurrency: [String: Decimal]

    /// Foreign spending that could NOT be converted, because the expense has
    /// neither `amountHome` nor a usable `exchangeRate`. These amounts are
    /// deliberately absent from `totalSpent`: showing them separately is
    /// honest, folding them in at face value is the bug this replaced.
    public var unconvertedTotalsByCurrency: [String: Decimal]

    /// Raw income per currency, before conversion.
    public var incomeTotalsByCurrency: [String: Decimal]

    /// Foreign income missing conversion data and therefore absent from
    /// `totalIncome`.
    public var unconvertedIncomeTotalsByCurrency: [String: Decimal]

    /// True when the month holds more than one currency, so the UI should
    /// show the currencies separately rather than one headline number.
    public var isMultiCurrency: Bool { totalsByCurrency.count > 1 }

    /// True when spending is missing from `totalSpent` because it could not
    /// be converted. The UI should say so rather than imply completeness.
    public var hasUnconvertedSpending: Bool { !unconvertedTotalsByCurrency.isEmpty }

    public var hasUnconvertedIncome: Bool { !unconvertedIncomeTotalsByCurrency.isEmpty }

    public init(
        categoryTotals: [String: Decimal],
        totalSpent: Decimal,
        totalSpentHome: Decimal,
        totalIncome: Decimal = .zero,
        transactionCount: Int,
        currency: String = "USD",
        totalsByCurrency: [String: Decimal] = [:],
        unconvertedTotalsByCurrency: [String: Decimal] = [:],
        incomeTotalsByCurrency: [String: Decimal] = [:],
        unconvertedIncomeTotalsByCurrency: [String: Decimal] = [:]
    ) {
        self.categoryTotals = categoryTotals
        self.totalSpent = totalSpent
        self.totalSpentHome = totalSpentHome
        self.totalIncome = totalIncome
        self.transactionCount = transactionCount
        self.currency = currency
        self.totalsByCurrency = totalsByCurrency
        self.unconvertedTotalsByCurrency = unconvertedTotalsByCurrency
        self.incomeTotalsByCurrency = incomeTotalsByCurrency
        self.unconvertedIncomeTotalsByCurrency = unconvertedIncomeTotalsByCurrency
    }

    // Summaries cached on disk by an older build have none of the
    // multicurrency fields. Decoding must tolerate that — a stale snapshot
    // should cost one slow launch, never a failure.
    private enum CodingKeys: String, CodingKey {
        case categoryTotals, totalSpent, totalSpentHome, totalIncome, transactionCount
        case currency, totalsByCurrency, unconvertedTotalsByCurrency
        case incomeTotalsByCurrency, unconvertedIncomeTotalsByCurrency
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        categoryTotals = try container.decodeIfPresent([String: Decimal].self, forKey: .categoryTotals) ?? [:]
        totalSpent = try container.decodeIfPresent(Decimal.self, forKey: .totalSpent) ?? .zero
        totalSpentHome = try container.decodeIfPresent(Decimal.self, forKey: .totalSpentHome) ?? totalSpent
        totalIncome = try container.decodeIfPresent(Decimal.self, forKey: .totalIncome) ?? .zero
        transactionCount = try container.decodeIfPresent(Int.self, forKey: .transactionCount) ?? 0
        currency = try container.decodeIfPresent(String.self, forKey: .currency) ?? "USD"
        totalsByCurrency = try container
            .decodeIfPresent([String: Decimal].self, forKey: .totalsByCurrency) ?? [:]
        unconvertedTotalsByCurrency = try container
            .decodeIfPresent([String: Decimal].self, forKey: .unconvertedTotalsByCurrency) ?? [:]
        incomeTotalsByCurrency = try container
            .decodeIfPresent([String: Decimal].self, forKey: .incomeTotalsByCurrency) ?? [:]
        unconvertedIncomeTotalsByCurrency = try container
            .decodeIfPresent([String: Decimal].self, forKey: .unconvertedIncomeTotalsByCurrency) ?? [:]
    }

    public static let empty = MonthlySummary(
        categoryTotals: [:],
        totalSpent: .zero,
        totalSpentHome: .zero,
        totalIncome: .zero,
        transactionCount: 0
    )

    // MARK: - Re-expressing a stored summary
    //
    // A persisted summary carries a headline (`totalSpent`) and the currency
    // it is denominated in (`currency`). The aggregate is written by a data
    // service that has no session and therefore does not know the VIEWER's
    // home currency — so the two can disagree, and when they do the headline
    // is a number about someone else's money.
    //
    // That disagreement used to be silent and total: the writer defaulted to
    // "USD", so for a user whose money is in rupees every amount failed to
    // convert, was correctly excluded from the USD headline, and the stored
    // `totalSpent` was ZERO. Home's six-month trend chart reads these
    // documents, so it drew a flat zero line for every non-USD user.
    //
    // `totalsByCurrency` is the conversion-free breakdown and is always
    // exact, so the reader — which does know the home currency — can rebuild
    // the headline from it.

    /// This summary expressed in `homeCurrency`.
    ///
    /// When the stored headline is already denominated in `homeCurrency` it
    /// is returned untouched: it was computed from raw expenses with per-row
    /// conversion data and is strictly better than anything derivable here.
    ///
    /// Otherwise the headline is rebuilt from `totalsByCurrency`: spending
    /// already in `homeCurrency` counts, and everything else moves to
    /// `unconvertedTotalsByCurrency` — the same rule the calculator applies,
    /// for the same reason. No cross-rate is invented, because the stored
    /// document does not carry one.
    ///
    /// For a single-currency month this is exact. For a mixed one it is
    /// honest but partial, and `hasUnconvertedSpending` says so.
    public func reconciled(to homeCurrency: String) -> MonthlySummary {
        let home = ExpenseSummaryCalculator.normalized(homeCurrency)
        guard ExpenseSummaryCalculator.normalized(currency) != home else { return self }

        var rebuilt = self
        rebuilt.currency = home
        rebuilt.totalSpent = totalsByCurrency[home] ?? .zero
        rebuilt.totalSpentHome = rebuilt.totalSpent
        rebuilt.unconvertedTotalsByCurrency = totalsByCurrency.filter { $0.key != home }
        rebuilt.totalIncome = incomeTotalsByCurrency[home] ?? .zero
        rebuilt.unconvertedIncomeTotalsByCurrency = incomeTotalsByCurrency.filter { $0.key != home }

        // Category totals were denominated in the OLD currency. Keeping them
        // would relabel one currency's per-category figures as another's,
        // which is the exact mistake this whole type exists to prevent.
        // They are recoverable only from raw expenses.
        rebuilt.categoryTotals = [:]
        return rebuilt
    }
}
