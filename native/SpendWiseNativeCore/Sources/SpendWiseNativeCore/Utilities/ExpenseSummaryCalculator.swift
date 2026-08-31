import Foundation

// MARK: - ExpenseSummaryCalculator
//
// Turns a month of expenses into the numbers Home, budgets and the widget
// display.
//
// THE RULE THIS FILE EXISTS TO ENFORCE: never add two currencies together.
//
// Until 2026-07 this calculator took a `homeCurrency` parameter and ignored
// it, summing every `amount` regardless of currency. A month holding ₹5,000
// and $20 reported 5,020 — a number in no currency at all — on Home, in the
// category breakdown, in budget progress and on the home screen widget. The
// conversion data (`amountHome`, `exchangeRate`) was already stored on every
// expense and simply never read.
//
// Every spending and income entry is resolved into `homeCurrency`, even when
// the month contains only one foreign currency. Anything that cannot be
// converted is EXCLUDED from the home-currency headline and returned in an
// explicit raw-currency bucket for the UI to show separately. This prevents a
// raw foreign amount from ever being relabelled as the user's home currency.
//
// `totalsByCurrency` is the honest, conversion-free breakdown and is always
// populated. When in doubt, display that.

public enum ExpenseSummaryCalculator {

    /// `homeCurrency` is REQUIRED, not defaulted.
    ///
    /// It used to default to "USD", and three call sites took that default —
    /// including the writer for the persisted monthly aggregate. Since an
    /// amount that cannot be converted into `homeCurrency` is deliberately
    /// EXCLUDED from the headline, a rupee user's entire month was excluded
    /// from a dollar total and stored as zero. A default here cannot be
    /// right for every caller, so there is no default: state the currency.
    ///
    /// A caller with no session (a data service) has `dominantCurrency(of:)`.
    public static func summarize(_ expenses: [Expense], homeCurrency: String) -> MonthlySummary {
        var categoryTotals: [String: Decimal] = [:]
        var totalsByCurrency: [String: Decimal] = [:]
        var incomeByCurrency: [String: Decimal] = [:]
        var count = 0
        var spending: [Expense] = []
        var income: [Expense] = []

        for expense in expenses {
            if expense.type == .income {
                incomeByCurrency[normalized(expense.currency), default: .zero] += expense.amount
                income.append(expense)
                continue
            }
            // Split-linked expenses count YOUR share, not the full fronted
            // amount — the personal↔Split bridge.
            totalsByCurrency[normalized(expense.currency), default: .zero] += expense.budgetAmount
            count += 1
            spending.append(expense)
        }

        let resolved = resolveTotals(
            spending: spending,
            totalsByCurrency: totalsByCurrency,
            homeCurrency: homeCurrency
        )
        let resolvedIncome = resolveIncome(income, homeCurrency: homeCurrency)

        // Category totals follow the same home-currency rule as the headline.
        for expense in spending {
            guard let value = resolved.contribution(expense) else { continue }
            categoryTotals[CategoryResolver.key(for: expense), default: .zero] += value
        }

        return MonthlySummary(
            categoryTotals: categoryTotals,
            totalSpent: resolved.total,
            totalSpentHome: resolved.total,
            totalIncome: resolvedIncome.total,
            transactionCount: count,
            currency: resolved.currency,
            totalsByCurrency: totalsByCurrency,
            unconvertedTotalsByCurrency: resolved.unconverted,
            incomeTotalsByCurrency: incomeByCurrency,
            unconvertedIncomeTotalsByCurrency: resolvedIncome.unconverted
        )
    }

    /// The currency a month should be summarised in when the viewer's home
    /// currency is genuinely unknowable — a data service writing an aggregate,
    /// with no session attached.
    ///
    /// A month held entirely in one currency has an obvious answer, and it is
    /// exact: summarise in that currency and record it in
    /// `MonthlySummary.currency`, so a reader who knows better can tell the
    /// two apart. A mixed month has no correct single answer, so this returns
    /// the largest bucket and relies on the reader calling
    /// `MonthlySummary.reconciled(to:)`.
    ///
    /// Returns nil only for an empty month, where the question is moot.
    public static func dominantCurrency(of expenses: [Expense]) -> String? {
        var totals: [String: Decimal] = [:]
        for expense in expenses where expense.type == .expense {
            totals[normalized(expense.currency), default: .zero] += expense.budgetAmount
        }
        if totals.isEmpty {
            for expense in expenses {
                totals[normalized(expense.currency), default: .zero] += expense.amount
            }
        }
        // Ties break on the code so two devices agree.
        return totals.max { lhs, rhs in
            lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value
        }?.key
    }

    // MARK: - The one place the currency rule lives

    /// The outcome of applying the currency rule to one month.
    struct ResolvedTotals {
        let total: Decimal
        let currency: String
        let unconverted: [String: Decimal]
        /// What this expense contributes to a total denominated in
        /// `currency`. nil means it is excluded because it could not be
        /// converted.
        let contribution: (Expense) -> Decimal?
    }

    static func resolveTotals(
        spending: [Expense],
        totalsByCurrency: [String: Decimal],
        homeCurrency: String
    ) -> ResolvedTotals {
        // Budgets and Home are denominated in the user's home currency. Never
        // infer their currency from the entries in a month: doing that made a
        // single foreign-only month look like home-currency money in the UI.
        let home = normalized(homeCurrency)
        var total: Decimal = .zero
        var unconverted: [String: Decimal] = [:]

        for expense in spending {
            if let converted = spendingContribution(expense, homeCurrency: home) {
                total += converted
            } else {
                unconverted[normalized(expense.currency), default: .zero] += expense.budgetAmount
            }
        }

        return ResolvedTotals(
            total: total,
            currency: home,
            unconverted: unconverted,
            contribution: { spendingContribution($0, homeCurrency: home) }
        )
    }

    struct ResolvedIncome {
        let total: Decimal
        let unconverted: [String: Decimal]
    }

    private static func resolveIncome(
        _ income: [Expense],
        homeCurrency: String
    ) -> ResolvedIncome {
        let home = normalized(homeCurrency)
        var total: Decimal = .zero
        var unconverted: [String: Decimal] = [:]

        for entry in income {
            if let converted = incomeContribution(entry, homeCurrency: home) {
                total += converted
            } else {
                unconverted[normalized(entry.currency), default: .zero] += entry.amount
            }
        }
        return ResolvedIncome(total: total, unconverted: unconverted)
    }

    /// Reusable safe contributions for Dashboard calculators. A nil value is
    /// not zero: it means the original-currency amount must be surfaced as
    /// unconverted instead of entering a home-currency total.
    static func spendingContribution(_ expense: Expense, homeCurrency: String) -> Decimal? {
        expense.budgetAmountInHome(homeCurrency: normalized(homeCurrency))
    }

    static func incomeContribution(_ income: Expense, homeCurrency: String) -> Decimal? {
        income.resolvedHomeAmount(homeCurrency: normalized(homeCurrency))
    }

    /// Currency codes are compared and keyed case-insensitively, so "usd" and
    /// "USD" are one bucket rather than two — which would otherwise make a
    /// single-currency month look mixed and trigger conversion for no reason.
    static func normalized(_ currency: String) -> String {
        let trimmed = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return trimmed.isEmpty ? "USD" : trimmed
    }
}
