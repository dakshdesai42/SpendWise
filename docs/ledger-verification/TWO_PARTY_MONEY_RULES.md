# Two-Party Money Rules — Specification & Verification

**Date:** 2026-07-30
**Subject:** How money is handled between two people in SpendWise, stated as enforceable rules, then tested.
**Evidence:** `ledger_sim.js` and `ledger_sim2.js` in this folder. Run with `node ledger_sim.js`. ~120,000 generated scenarios.

This document does two things: it writes down the rules the ledger *must* obey, and it reports what happened when those rules were executed against the real logic rather than reasoned about by eye.

---

## Part 1 — The Rules

These are the invariants. Each is stated so it can be tested, and each is tagged with its verification status.

### R1 — Antisymmetry (the master rule)

> For any two people A and B, in any currency: **what A's device believes B owes must be exactly the negative of what B's device believes A owes.**

```
balances(A)[B][currency]  ==  −balances(B)[A][currency]
```

This is the rule everything else serves. If it holds, the two people are looking at the same ledger. If it breaks, they are in an argument the app caused.

**Status: HOLDS** for all well-formed documents (20,000 randomized ledgers, zero violations). **BREAKS** on one malformed input — see F1.

### R2 — Derived, never stored

> Balances are recomputed from expenses and settlements on every read. No balance is ever persisted.

Implemented correctly. `SplitBalanceCalculator.balancesByCurrency` is a pure function; the comment at line 5 states the intent ("Balances are always derived (never stored) so they can't drift"). This is why the ledger is self-healing after a bad write is deleted.

### R3 — One seat per person

> A uid appears **at most once** in `participants`. Cardinality carries no meaning; presence does.

**Status: NOT ENFORCED at the data layer.** This is F1 below. The rule is honored by the create path and violated by nothing the UI can produce, but nothing rejects a document that breaks it.

### R4 — Shares reconcile with the total

> `sum(splitAmounts.values()) == amount`, within one rounding penny, and every key in `splitAmounts` is a participant.

Enforced server-side by `validateSplitExpenseIntegrity` (`splitIntegrity.ts:66-84`). Cannot be enforced in Firestore rules — rules cannot iterate a map. This is the reason that trigger exists.

⚠️ Enforcement is **asynchronous and unretried** — see the H2 finding in `AUDIT_2026-07-30.md`.

### R5 — Money is exact, never binary floating point

> All client money is `Decimal`. Division rounds **down** to 2 places; the remainder goes to the payer.

`SplitAllocationCalculator.allocate` (`SplitAllocation.swift:61-75`). Verified: £10.00 split three ways yields 3.33 / 3.33 / 3.34, summing exactly to 10.00.

The server uses JavaScript `number` (binary float) for the same math. Divergence measured over 20,000 FX cases: **max 1.5 × 10⁻¹¹** — far under a cent, and the server only ever compares against a 0.01 threshold. Acceptable, but it is a genuine dual implementation, so R5 is a client guarantee, not a system-wide one.

### R6 — Negative shares can never move money

> A share below zero is clamped to zero before it touches a balance.

`max(expense.splitAmounts[uid] ?? 0, 0)` at `SplitBalanceCalculator.swift:34, 38, 45`. Verified symmetric under clamping, and the integrity trigger independently flags the document. Two layers, both working.

### R7 — Currencies never mix

> Balances bucket by settlement currency. Two amounts in different currencies are never added.

`balancesByCurrency` returns `[currency: [uid: amount]]`. The single-currency `balances()` helper carries an explicit warning (lines 64-72) that it is unsafe on a mixed ledger, and nothing in the app calls it. Correct, and honestly documented.

### R8 — Conservation in the settle-up plan

> The suggested payments must move exactly the debt that exists — no more, no less — and no one may be asked to pay more than they owe.

**Status: HOLDS.** 30,000 randomized zero-sum groups of 2–8 people: zero conservation violations, zero overpayments, zero plans exceeding *n−1* transfers, zero non-termination.

### R9 — Determinism

> Every device derives an identical settle-up plan from an identical ledger.

This matters because settlements are recorded against the row the user tapped. If two phones show different plans, two people record different payments for the same debt.

**Status: HOLDS.** 10,000 ledgers, each planned twice with shuffled input ordering: zero divergent plans. The canonical sort plus uid tie-breaks do their job.

### R10 — Settle-to-zero round trip

> If B pays exactly the number A's screen displays, the balance becomes exactly zero.

**Status: HOLDS.** 20,000 cases, zero non-zero residuals.

### R11 — Dedupe by document id, authoritative copy first

> The ledger holds one record per id. `canonical()` keeps the **first** occurrence, so every caller must place the authoritative copy at the front.

**Status: HOLDS, by caller discipline rather than by construction.** All five call sites honor it (`SplitLedger.swift:108, 115, 119, 143, 146`). Noted as fragile: the ordering contract is invisible at the call site, and a future caller that passes `existing + fresh` would silently make stale data win. A timestamp-based tie-break would make the rule enforce itself.

### R12 — Absent from a live delivery means deleted

> A live query returns the complete current answer for its slice. An id it used to deliver and no longer does was deleted, and must vanish from the ledger.

**Status: HOLDS, and correctly so** — but only because the queries are unbounded. Verified: the `splitExpenses` listener (`FirestoreHelpers.swift:462`) and both `settlements` listeners (`:480, :492`) carry **no** `.limit`. The `.limit(to: 200)` at `:536` is on `splitEvents` (change history), which is assigned wholesale and never affects balances.

⚠️ **This rule is load-bearing and undefended.** Adding a `.limit` or pagination to either balance-carrying query would silently convert "outside the window" into "deleted," and old payments would disappear from balances. Simulated in test 17: the record drops and the debt it settled comes back.

### R13 — Two settlement slices, one answer

> Firestore cannot OR across fields, so "money I paid" and "money I received" are two queries. They must be merged into one complete answer **before** delete-detection runs.

**Status: HOLDS.** `FirebaseUserSettlementsMerger` (`FirestoreHelpers.swift:479`) combines both slices before delivery. Had it not, the two listeners would have repeatedly evicted each other's records under R12 — every payment you made would delete every payment you received, and back again.

### R14 — Sub-penny dust is dropped, consistently

> Residuals under 1¢ are not shown and not chased.

Applied at `SplitBalanceCalculator.swift:56`. Verified symmetric at the boundary: 0.009 is dropped for both parties, 0.010 is kept for both. No case where one side sees dust and the other sees zero.

⚠️ One inconsistency — see F2.

---

## Part 2 — What the simulation found

### F1 — Duplicate participant breaks antisymmetry — MEDIUM

**The one place R1 fails.**

```
participants:  ["A", "B", "B"]     ← B listed twice
splitAmounts:  {A: 50, B: 50}      ← a map, so only one B entry
amount:        100
paidBy:        "A"
```

| | |
|---|---|
| Firestore rules | **allow the write** — `size()` is 3, `hasAll` is a subset test, `paidBy in participants` passes |
| `validateSplitExpenseIntegrity` | **passes clean** — shares sum to 100, both keys are participants |
| A's device says B owes | **100.00** |
| B's device says B owes | **50.00** |

**Cause:** `SplitBalanceCalculator.swift:33` iterates the array, not a set:

```swift
for uid in expense.participants where uid != currentUid {
    let share = max(expense.splitAmounts[uid] ?? 0, 0) * rate
    byCurrency[currency, default: [:]][uid, default: 0] += share
}
```

The payer's branch adds once per array element. The non-payer branch (`:38`) reads `splitAmounts[currentUid]` exactly once. The asymmetry is structural.

`participants` is `[String]` (`SplitModels.swift:291`) and is decoded raw with no normalization (`FirestoreHelpers.swift:793`).

**Why this is Medium and not Critical — three mitigations, verified:**

1. **The create path already dedupes**, and names this exact attack in a comment (`SplitViewModel.swift:1875-1877`):
   ```swift
   // One seat per person: a duplicated uid ([A, victim, victim]) makes
   // devices disagree on shares. Dedupe preserving order.
   var seenUids = Set<String>()
   let participants = participants.filter { seenUids.insert($0).inserted }
   ```
2. **The UI cannot produce one.** Participant selection is `Set<String>`-backed throughout; group rosters, Splitwise import, and `equalSplit` all dedupe. A tampered client or a direct API call is required.
3. **Editing a tampered document self-heals it** — edit mode reseeds from `Set(...)` (`SplitSheets.swift:440`).

**But three gaps remain:**

1. **`updateExpense` does not dedupe.** `SplitViewModel.swift:2023` is a bare `guard participants.count >= 2` where its sibling at `:1877` has the `Set` filter. Not currently reachable — its only caller passes set-derived input — but it is one refactor from being a live write path.
2. **The detector reports without mitigating.** `auditDoubleEntrySymmetry` (`SplitViewModel.swift:488-514`) recomputes the counterpart's view and compares. Here drift is 50.00, far over its 0.02 threshold. In DEBUG it trips `assertionFailure`; in RELEASE it fires one analytics event — **and then displays the wrong 100 anyway.**
3. **The server has the same flaw.** `groupLedgerBalance.ts:107-110` uses the same array loop, so a duplicate also inflates `ledgerIsSettled`. That one fails safe (an inflated debt preserves rather than deletes), but client and server are wrong together.

**Fix — normalize at the boundary, not at each consumer:**

```swift
// FirestoreHelpers.swift:793
var seen = Set<String>()
let participants = (data["participants"] as? [String] ?? []).filter { seen.insert($0).inserted }
```

```ts
// groupLedgerBalance.ts:103-105
const participants = [...new Set(
  Array.isArray(data.participants)
    ? (data.participants as unknown[]).filter((x): x is string => typeof x === 'string')
    : []
)];
```

Optionally add a `new Set(participants).size !== participants.length` reason to `splitIntegrity.ts` so such documents get flagged rather than silently normalized.

### F2 — Dust boundary mismatch strands a position — LOW

`suggestTransfers` admits positions at **≥ 0.005** (`SplitBalanceCalculator.swift:157`) but `matchWithinPocket` prunes at **< 0.01** on every pass (`:254`).

A net position between those two values enters the plan and is then immediately pruned, producing no transfer:

```
position ±0.005 → enters plan: true, transfers produced: 0
position ±0.007 → enters plan: true, transfers produced: 0
position ±0.009 → enters plan: true, transfers produced: 0
position ±0.010 → enters plan: true, transfers produced: 1
```

Real impact is sub-penny, and `balancesByCurrency` already filters at 0.01 before most callers reach this, so it is mostly unreachable. Worth aligning the two constants anyway — a mismatch like this is the kind of thing that becomes a real bug when one of the numbers is later tuned.

---

## Part 3 — Suspected, then refuted

Recorded so they are not re-raised. Each was a plausible failure that the code turned out to have already handled.

| Suspicion | Verdict | What actually handles it |
|---|---|---|
| Old payments fall out of a windowed live query and get treated as deleted | **Refuted** | Balance-carrying queries carry no `.limit`. The 200-cap is on `splitEvents`, which never touches balances. |
| The two settlement listeners evict each other's records | **Refuted** | `FirebaseUserSettlementsMerger` combines both slices before delete-detection runs. |
| `canonical()` first-wins lets a stale copy beat a newer edit | **Refuted in practice** | All five call sites place the authoritative copy first. Fragile contract, not a live bug. |
| Optimistic insert double-counts against the server echo | **Refuted** | Dedupe is by document id and the client pre-generates it, so the echo replaces rather than duplicates. |
| Settle-up plan can overpay, lose money, or loop | **Refuted** | 30,000 randomized groups: zero violations on all four properties. |
| Money held as `Double` on the client | **Refuted** | `Decimal` throughout, round-down with remainder to payer. |
| Manual `.amounts` split leaks a penny | **Refuted** | `SplitAllocationCalculator.settled` is on the save path and closes the gap. |

---

## Part 4 — Where the real risk sits

The arithmetic is not the weak point. Across ~120,000 generated scenarios, every core money property held. What the evidence points at instead:

1. **The integrity trigger is a single point of failure with no retry.** R4 cannot be enforced in Firestore rules, so `validateSplitExpenseIntegrity` is the only thing standing between a forged `splitAmounts` and everyone's balances — and it is `onDocumentWritten` without `retry: true`, while its neighbour in the same file has it. (H2 in `AUDIT_2026-07-30.md`.)

2. **Two independent implementations of the same math.** Swift `Decimal` on the client, JavaScript float on the server, kept in sync by a comment that says "The two MUST agree." They currently agree to 1.5 × 10⁻¹¹. Nothing tests that they still will after the next edit.

3. **Load-bearing rules with no test pinning them.** R12 and R13 are each one innocent-looking change away from silently deleting money — adding a `.limit` for performance, or dispatching the two settlement slices separately. Neither has a regression test.

**Suggested next step:** port the invariants in Part 1 into `SpendWiseNativeCoreTests` as property tests (R1, R8, R9, R10 especially), so they fail in CI rather than in someone's ledger. The two harnesses here are executable specifications of what those tests should assert.
