# Money math and error handling audit

2026-07-30. Read-only audit plus tests. **No behaviour was changed.** Where
the code is wrong, there is a test asserting what it does *today*, marked
`⚠️ DOCUMENTED`, so the suite stays green and the bug is visible instead of
buried.

The only file edited outside the test directories is
`backend/functions/package.json`, to add the new test to `npm test`.

---

## Ranked findings

Ranked by whether a user loses money or is shown a number they will act on.

### 1. Month totals add unlike currencies without converting — **wrong numbers, every travelling user**

`ExpenseSummaryCalculator.summarize` takes a `homeCurrency` parameter and
never reads it. Every expense's raw `amount` is added regardless of currency,
and `totalSpentHome` is assigned the same figure as `totalSpent`. A month with
₹5,000 and $20 in it reports **5,020 of nothing**.

`BudgetSpendingCalculator` does the same.

What makes this fixable today: `Expense.resolvedHomeAmount(homeCurrency:)`
already exists, is correct, and reads the `amountHome` / `exchangeRate` fields
that are already written on every expense. **It has no callers anywhere in the
app.**

Blast radius: Home totals, the category breakdown, budget progress, the
widget, monthly trends, and every insight derived from them.

- Test: `multiCurrencyTotalsAreNotConverted`, `homeAmountResolutionOrder`
- Decision needed: wire `resolvedHomeAmount` into both calculators. The open
  question is what to do with a foreign expense that has neither
  `amountHome` nor `exchangeRate` — it currently returns nil, and "skip it"
  and "count it raw" are both defensible.

### 2. A month that fails to load becomes a zero month — **silently wrong history**

`MerchantDetailViewModel.load` fetches each month with
`(try? await expensesService.expenses(...)) ?? []`. A failed month becomes an
empty month: the total under-reports, the chart draws a real-looking zero bar,
and `errorMessage` stays nil so the screen looks fully loaded.

This is the same shape as the offline-queue bug fixed in item 4 — "couldn't
read" treated as "nothing there".

Worth noting: because the only throwing call is inside the task group and
every inner call is `try?`, the `catch` that sets `errorMessage` on this
screen is effectively **unreachable**.

- Test: `failedMonthBecomesZero`, `completeHistoryTotals`
- Sibling, milder: `BudgetViewModel` loads the previous month with
  `(try? …) ?? []`, so predictions and trends silently reason over an empty
  history (`previousMonthFailureLooksEmpty`).

### 3. `SplitViewModel.load` can mix fresh and stale data — **temporarily wrong balances**

Friends, expenses, settlements and groups are each loaded with `try?`. On a
partial failure the successful collections are replaced and the failed ones
keep their previous values, then `recomputeBalances` runs over the mixture.
Settlements landing while expenses fail produces balances derived from new
payments against an old bill list.

The user is told only "Some shared expenses couldn't load. Pull to refresh."
while a wrong number is on screen.

Not covered by a test here — it needs a `SplitService` stub with per-call
failure injection, which is a bigger fixture than this pass warranted. Listed
because it is the highest-severity thing I found that is *not* yet pinned.

### 4. A duplicated participant makes shares sum to less than the bill

`SplitExpense.equalSplit` divides by `participants.count` (which counts a
duplicate) but writes into a dictionary (which collapses it), and computes the
remainder against the inflated count. `["a", "a", "b"]` on a 30.00 bill
allocates **20.00**.

Not currently reachable — the composer builds participants from a `Set` — so
this is a latent trap rather than a live bug. Cheap to fix by deduping first;
listed because fixing it changes stored allocations.

- Test: `duplicateParticipantLosesMoney`

### 5. Manual amounts a penny short are accepted as balanced

`SplitAllocationCalculator.isBalanced` accepts an assignment within
`tolerance` (0.01) of the total, and stores it as entered. Three people typing
33.33 for a 100.00 bill is "balanced" with a cent unassigned. Every other
split method pushes the remainder to the payer; this one does not.

The server agrees rather than rejecting — `splitIntegrity.ts` uses
`PENNY = 0.02` — so the doc is stored and counted. It is a deliberate
tolerance for human entry, but the consequence is a ledger row whose shares do
not sum to its total.

- Test: `manualAmountsToleranceLosesAPenny`

### 6. The settle-up plan can overpay by up to a penny

`SettlementSuggestionCalculator`'s "exact twin" phase treats two positions
within 0.01 of each other as equal and pays the **debtor's** figure. Positions
of −10.009 and +10.000 produce a 10.009 payment. It is below the dust
threshold everything else uses, so nothing visibly breaks, but it is the one
place the plan is not arithmetically exact.

- Test: `twinMatchingLeavesSubPennyDust`

### 7. Three-decimal currencies are truncated to two places

`FirestoreHelpers.toFirestoreNumber` / `toDecimal` round to exactly 2dp on
both write and read. For KWD, BHD, JOD, TND and OMR — which have three minor
units — 1.234 is stored as 1.23. Whether this matters depends on whether those
currencies are offered; flagged so the decision is deliberate.

- Test: `threeDecimalCurrenciesLosePrecision`

### 8. `balances(currentUid:)` sums unlike currencies

The single-currency helper adds the per-currency buckets together, so a mixed
ledger yields a number in no currency (₹500 + $50 = 550). The doc comment says
so and Split home uses `balancesByCurrency`, but the trap is public and easy
to walk into.

- Test: `mixedCurrencyRollupIsMeaningless`

### 9. Splitwise import picks the group currency non-deterministically

`currencyCounts.max { $0.value < $1.value }` over a dictionary: on a tie
between two currencies the winner depends on dictionary iteration order, so
the same CSV can import into different settlement currencies on two runs.

---

## Where money is a Double

Asked for explicitly. Every place an amount is not a `Decimal`:

| Where | What it is | Verdict |
| --- | --- | --- |
| Firestore documents | float64 — Firestore has no decimal type | **Unavoidable, and handled.** Amounts are rounded to 2dp on write and again on read, which makes the round trip lossless. Pinned by `twoDecimalAmountsRoundTrip`. |
| `backend/functions/**` | all `number` | **Real, bounded.** The server mirror of the balance math sums floats and judges "settled" against `SETTLED_EPSILON = 0.01`. This gate decides whether a deleted group's ledger is destroyed. Measured drift over 500 rows is < 1e-9 — six orders of magnitude below the threshold. Pinned by `moneyPrecision.test.ts`. |
| `SplitBalanceCalculator` comparisons | `doubleValue` for `abs(x) >= 0.01` dust tests | Comparison only, never arithmetic. Fine. |
| `optimalZeroSumPockets` | `Int((net.doubleValue * 100).rounded())` | Converts to integer cents for a subset-sum search. Exact for any amount under ~9e13; the server caps amounts at 1e9. Fine. |
| `BudgetViewModel.friendlyCeil` | full Double round trip | Cosmetic — rounds a *suggested* budget up to the nearest 10/50/100. Never touches a recorded amount. |

Everything in the recording and balance path on the client is `Decimal`.
No `Float`/`Double` accumulation of user money was found on the client.

---

## What is correct (and now locked in)

- **Splitting always reconciles.** Every method — equal, weighted,
  percentages, shares — rounds each share DOWN to 2dp and gives the remainder
  to the payer, so shares sum to the total exactly. Verified across
  0.01 → 999,999.99 and 2 → 9 participants.
- **Percentages that don't total 100 are refused**, rather than silently
  dropping the missing slice.
- **Negative and zero inputs are refused or clamped** at every layer: negative
  weights refused, negative stored shares clamped to zero in the balance math,
  negative settlements clamped, zero/negative FX rates falling back to 1
  rather than to 0. Confirmed on the server too.
- **Balances are symmetric.** What I say you owe me is exactly what you say
  you owe me, and paying it takes the pair to zero.
- **Currencies never net against each other** in `balancesByCurrency`, and a
  frozen FX rate converts both sides consistently.
- **No float drift.** 100 bills of 0.20 and 1,000 expenses of 0.07 sum
  exactly.
- **Settle-up plans are sound**: they cancel the given positions exactly, never
  self-pay, never exceed *people − 1* payments, split disjoint groups into
  independent pairs, and are byte-identical across runs (which matters,
  because settles are recorded against the displayed rows).
- **Safe-to-spend arithmetic reconciles with its own receipts**, never divides
  by zero days, and reports a negative figure when over budget rather than
  clamping.
- **Spinners always stop.** Every view model resets `isLoading` in a `defer`
  guarded by a request id; no path leaves it stranded, including when every
  underlying read throws.
- **Home surfaces load failures** and keeps the last known figures rather than
  blanking to zero.
- **The Splitwise import force-unwraps are safe** — `mapping[name]!` at
  `SplitwiseImport.swift:439–478` looked alarming, but line 424 guards
  `active.keys.allSatisfy { mapping[$0] != nil }` before any of them. Not a
  crash risk.

---

## What I checked

**Math:** `SplitAllocation`, `SplitExpense.equalSplit`, `SplitBalanceCalculator`,
`SettlementSuggestionCalculator`, `ExpenseSummaryCalculator`,
`BudgetSpendingCalculator`, `CashflowCalculator`, `Expense.budgetAmount` and
`resolvedHomeAmount`, `FirestoreHelpers` amount coercion,
`SpendingPredictionEngine`, `BudgetViewModel.friendlyCeil`,
`backend/utils/groupLedgerBalance.ts`, `splitIntegrity.ts` share validation,
and the money-related clauses in `firestore.rules`.

**Errors:** every `try?` outside JSON/file plumbing, every `catch` block in
`Features/`, force unwraps and raw array subscripts across `Features/` and
`Utilities/`, `isLoading` lifecycle in all nine view models that have one, and
the partial-failure paths in `SplitViewModel.load`, `refreshGroupSettlements`,
`MerchantDetailViewModel.load` and `BudgetViewModel.load`.

**Not checked:** UI-layer formatting and display rounding; the Plaid import
path in `plaidSync.ts`; notification scheduling arithmetic; anything requiring
the Firestore emulator.

---

## Test commands

Swift (79 checks across the two new files):

```bash
cd native/SpendWiseNativeCore
swift test --filter 'Money:'      # the math suites
swift test --filter 'Errors:'     # the error-handling suites
swift test                        # everything
```

Backend (18 checks, **run and passing**):

```bash
cd backend/functions && npm test
```

To run only the new backend file without a full build:

```bash
cd backend/functions
npx tsc src/utils/groupLedgerBalance.ts src/utils/moneyPrecision.test.ts \
  --outDir /tmp/mp --module commonjs --target es2020 --strict --skipLibCheck
node /tmp/mp/moneyPrecision.test.js
```

### New test files

| File | Suites |
| --- | --- |
| `native/.../Tests/…/Money/MoneyMathTests.swift` | `Money: splitting a bill`, `Money: balances`, `Money: settle-up plans`, `Money: personal totals`, `Money: safe to spend` |
| `native/.../Tests/…/Money/SilentFailureTests.swift` | `Errors: merchant history`, `Errors: budget`, `Errors: home`, `Errors: amount coercion` |
| `backend/functions/src/utils/moneyPrecision.test.ts` | float drift, the settled threshold, hostile inputs, currency/FX, closed rings |

The Swift files depend only on types that predate the items 1–4 work, so they
compile and run whether or not that has landed.
