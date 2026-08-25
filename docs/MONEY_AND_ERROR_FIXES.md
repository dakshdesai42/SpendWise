# Money and error handling: the fixes

Follow-up to `MONEY_AND_ERROR_AUDIT.md`. Everything the audit found is now
either fixed, or recorded as a deliberate decision with a test pinning it.

**Not compiled.** Same caveat as the rest of this work — treat the first
`swift test` as part of review. The backend tests were run and pass.

Two corrections to the audit itself are at the bottom. One of them found a
second instance of the main bug.

---

## 1. Multi-currency totals — fixed

**Was:** `ExpenseSummaryCalculator.summarize` took a `homeCurrency` parameter
and never read it. Every `amount` was added regardless of currency, so a month
with ₹5,000 and $20 reported 5,020 on Home, in the category breakdown, in
budget progress and on the widget.

**Now:** one rule, in one place — *never add two currencies together.*

- **Single-currency month** → the exact sum, with `currency` naming it. No
  conversion is attempted at all, so a wrong or unset home currency cannot
  corrupt the common case. This is the important part of the design: it makes
  the path almost every user is on immune to a mis-threaded parameter, which
  is how this bug would otherwise come back.
- **Mixed month** → converted into the home currency using `amountHome` /
  `exchangeRate`, which were already stored on every expense and had no
  callers anywhere in the app.
- **Can't convert?** Reported in `unconvertedTotalsByCurrency` and shown
  separately, per your call. Never folded in at face value (the old bug),
  never silently dropped (the other way to be wrong).

`totalsByCurrency` is always populated with the honest, conversion-free
breakdown — that's what the UI should show for a mixed month.

**Touched:** `MonthlySummary` (new fields, with a tolerant decoder so cached
summaries from older builds still load), `BudgetSpendingSummary`,
`ExpenseSummaryCalculator`, `BudgetSpendingCalculator`,
`Expense.budgetAmountInHome(homeCurrency:)`, plus a `homeCurrency` property on
the expenses and budget view models, set from the profile in one place in the
host.

**Note on split shares:** converting a split expense is not just
`resolvedHomeAmount` — your share is a fraction of the recorded amount, and
`amountHome` converts the whole. `budgetAmountInHome` applies the same ratio
the split did.

**UI work still to do (not done here):** nothing reads
`isMultiCurrency`, `totalsByCurrency` or `hasUnconvertedSpending` yet. The
data is correct and available; showing "£120 + ₹5,000" instead of one number,
and a note when something couldn't be converted, is a design decision I left
for you.

---

## 2. Merchant history silently zeroing failed months — fixed

**Was:** `(try? await …) ?? []` per month. A dropped connection became a
confident zero — total under-reported, chart drew a real-looking zero bar,
`errorMessage` stayed nil.

**Now:** `nil` means unknown. Failed months are listed in
`unavailableMonths`, their chart entry carries `isAvailable: false`, and the
screen says the totals are incomplete — with different wording for "one month
missing" versus "nothing loaded at all".

Also removed a `do`/`catch` whose `catch` was unreachable, because every call
inside it was `try?`.

**UI work still to do:** `MerchantDetailView` doesn't read `isAvailable` yet,
so an unavailable month still draws as a zero bar. The flag is there for it.

---

## 3. Split ledger loading half-updated — fixed

**Was:** bills and payments each loaded with `try?`. If payments succeeded and
bills failed, balances were recomputed from fresh payments against a stale
bill list — a wrong number about money owed, with only "pull to refresh"
under it.

**Now:** the ledger moves as one or not at all. If either half fails, the last
coherent ledger stays and the failure is reported. Showing the previous answer
for a few more seconds beats showing a wrong one.

---

## 4. Duplicate participant losing money — fixed

`equalSplit` divided by `participants.count` (which counted a duplicate) but
wrote into a dictionary (which collapsed it), then computed the remainder
against the inflated count. `["a", "a", "b"]` on a £30 bill stored £20.

Now dedupes first, preserving order so the remainder target stays
deterministic. Not reachable from today's UI; a new entry point would have
walked straight into it.

---

## 5. Manual split amounts — fixed at the API level

**Correction to the audit:** I reported that a penny-short manual assignment
gets stored short. It doesn't — the composer sheet already absorbed the
remainder onto the payer inline. The audit overstated this; no user was
affected.

The real problem was that the rule lived in one screen's private property and
nowhere else, so `SplitAllocationCalculator` itself happily accepted an
assignment that didn't add up, and nothing tested it.

**Now:** `SplitAllocationCalculator.settled(total:assigned:payer:)` is that
step, the composer calls it, and it's covered. It also refuses an assignment
that's genuinely wrong rather than papering over it.

---

## 6. Settle-up overpaying by under a penny — fixed

The "exact twin" phase treats positions within a penny of each other as equal
so one payment retires both. It paid the *debtor's* figure, so −10.009 against
+10.000 asked for 10.009.

Now pays the smaller of the two. Nobody is asked for more than they owe, and
the sub-penny remainder is below the dust threshold every balance surface
already applies. There's a property test over several ledger shapes asserting
no suggested payment ever exceeds the payer's debt.

---

## 7. Three-decimal currencies — accepted, pinned

KWD, BHD and OMR are in `SupportedCurrencies` and use three minor units;
amounts round to two everywhere, so 1.234 stores as 1.23.

Per your call, not fixed: it's a storage-format change across the client, the
server validator and every existing record — a migration, not a patch. The
test now says `KNOWN LIMITATION` and pins the behaviour, so whoever does the
migration gets a failing test pointing at the right place.

---

## 8. `balances(currentUid:)` adding unlike currencies — documented, not changed

Nothing in the app calls it; every balance surface uses `balancesByCurrency`.
Left as-is with a much blunter doc comment and a `BY DESIGN` test that also
demonstrates the correct alternative, so anyone reaching for the
simpler-looking helper sees the trap.

---

## 9. Splitwise import currency tie-break — fixed

`max(by:)` over a dictionary picked an arbitrary winner when two currencies
appeared equally often, so the same CSV could import into different settlement
currencies on two runs. Ties now go to the alphabetically first code.

---

## 10. The aggregate that feeds the trends chart — fixed (found during the fix)

**This wasn't in the audit.** While wiring up the currency rule I found
`FirebaseExpensesService.updateMonthlySummary` doing its own raw summing — the
same "add unlike currencies" bug, in a second place. It writes the
denormalized `monthlySummaries/{month}` document that Home's **six-month
trends chart** reads.

It also used `amountHome ?? budgetAmount`, i.e. the "count it raw if you can't
convert it" policy you explicitly did not choose, and didn't scale split
shares.

**Now:** it calls `ExpenseSummaryCalculator.summarize`, so there is exactly
one implementation of the rule. It persists `currency` and `totalsByCurrency`
alongside the headline, and the read path decodes them (tolerating older
documents that have neither).

---

## Tests

| Suite | Count | What changed |
| --- | --- | --- |
| `Money: splitting a bill` | 20 | duplicate-participant fix, five new tests for `settled(...)` |
| `Money: balances` | 12 | `BY DESIGN` reframing of the mixed-currency helper |
| `Money: settle-up plans` | 11 | overpay fix, plus a property test across four ledger shapes |
| `Money: personal totals` | 15 | nine new tests for the currency rule, including the single-currency immunity guard and legacy decoding |
| `Money: safe to spend` | 4 | unchanged |
| `Errors: merchant history` | 7 | four new tests for available vs unavailable months |
| `Errors: budget` | 4 | history-unavailable flag |
| `Errors: home` | 2 | unchanged |
| `Errors: amount coercion` | 2 | three-decimal test relabelled as a known limitation |

The two most valuable new tests, if you only read two:

- `singleCurrencyIsImmuneToAWrongHomeCurrency` — runs the same
  single-currency month through four different home currencies including an
  empty string, and asserts the total is exact every time. This is the
  regression guard for the whole change.
- `noPaymentExceedsTheDebt` — property test asserting no settle-up plan ever
  asks anyone to pay more than they owe, across four ledger shapes.

```bash
cd native/SpendWiseNativeCore
swift test --filter 'Money:'
swift test --filter 'Errors:'

cd backend/functions && npm test   # 18/18, run and passing
```

---

## What I'd want you to look at

1. **The UI half of the currency fix isn't done.** The data is right; nothing
   displays the per-currency breakdown or the "couldn't convert" note yet.
2. **`homeCurrency` reaches the view models via one `onChange` in the host.**
   If the profile is nil on a cold launch the default "USD" applies until it
   loads — harmless because of the single-currency rule, but worth knowing.
3. **The trends chart aggregate rewrites on the next expense change.** Existing
   `monthlySummaries` documents keep their old values until then; they decode
   fine, they're just missing the currency fields.
