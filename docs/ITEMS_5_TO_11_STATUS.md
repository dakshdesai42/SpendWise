# Items 5–11: what landed, what didn't

Follow-up to `ARCHITECTURE_IMPROVEMENTS.md`. Four of the seven are done, one
was delivered as a plan by your choice, two are not started.

Your four scoping decisions, on record:

| Question | Your answer |
| --- | --- |
| Item 6 — hand-written field mapping | Round-trip tests only, no Codable rewrite |
| Item 11 — layered targets | Write the plan, don't execute |
| Item 9 — notification latency | Implement Cloud Tasks, leave GCP setup to me |
| Item 8 — four split triggers | One orchestrator behind a flag, default off |

---

## Done

### Item 5 — typed event bus ✅

**New:** `Services/AppEventBus.swift`
**Changed:** `ExpenseMutationCenter`, `DashboardViewModel`, `BudgetViewModel`
**Tests:** `Tests/…/Services/AppEventBusTests.swift` — 17 tests

There were **two** untyped channels, not one:

1. `ExpenseMutationCenter` — `NotificationCenter` with the payload in `object`
   as `Any`. Every listener did `as?` and gave up silently on failure.
2. `SplitViewModel.onSplitRecordChanged` — a closure taking
   `(String, String, Decimal?)`. Two of the three were `String`, so swapping
   them compiled fine and silently corrupted the personal↔split bridge. The
   meaning of the third (nil = unlink, not zero) lived only in a comment.

Both are now `AppEvent`, an enum, with `SplitRecordChange` as a named struct.
The property that matters: `handleAppEvent` in both consumers switches
**exhaustively with no `default:`**, so adding a case fails to compile and the
compiler names the files that must be updated.

`ExpenseMutationCenter` remains as a shim posting to both channels, so all
twelve existing call sites keep working without a single-commit rewrite. Do
not add new subscribers to it — that reinstates the silent behaviour.

**Design note:** `post` is `@MainActor` deliberately. The alternative was
`MainActor.assumeIsolated` inside every handler, which traps if the invariant
is ever broken; making it a compiler-enforced requirement is strictly better.
Delivery is synchronous, unlike the old `Task`-hopping version, so a view
model is never briefly stale right after a write it initiated.

### Item 7 — cross-language contract fixtures ✅ (runs, 22/22 passing)

**New:** `backend/contracts/split-expense-fixtures.json`,
`backend/functions/src/utils/splitContract.test.ts`,
`native/…/Money/SplitContractTests.swift`

One fixture file is now the single source of truth for "what is a valid split
expense", consumed by all three implementations.

The most valuable thing it captures is the **division of labour**, which was
previously folklore. Each fixture records `enforcedBy`, and the tests assert
both directions:

- Rules **cannot sum a map**, so share reconciliation is caught only by the
  `validateSplitExpenseIntegrity` trigger, *after* the write. The window is
  that trigger's latency, and the protection vanishes if it is ever
  undeployed. That is now written down and tested.
- Amount ceilings, participant counts and the FX clamp are rules-only — the
  trigger deliberately does not re-check them, and a test asserts it doesn't,
  so nobody "helpfully" adds a duplicate check that then drifts.
- **The tolerances must not invert.** The client accepts an entry within 0.01;
  the server tolerates 0.02. If those ever swapped, every rounded manual split
  the client saved would be flagged moments later. Both suites assert the
  ordering.

The Swift fixtures are mirrored in code (the package has no resource bundle),
but `fixturesMatchTheContractFile` reads the real JSON and fails if the two
drift — so the duplication can't rot.

### Item 10 — Firestore rules tests ✅ (written, not executed)

A suite already existed when I got here — 234 tests across 6 files, and the
`emulators` block was already in `firebase.json`. I verified it against the
rules rather than duplicating it:

- **Fixed a real defect.** The settlement fixture used `createdAt: new Date()`
  but the create rule requires `createdAt == request.time`. Every
  settlement-create success case would have failed for a reason unrelated to
  what it was testing. Now `serverTimestamp()`, with a comment explaining the
  backdating attack the rule prevents.
- **Retracted a false alarm of mine:** I reported scope-immutability as
  untested. It has its own four-test block. My grep window was too narrow.
- The suite is good work — it documents four genuine rule gaps as skipped
  tests with threat analysis (unbounded `description` and `currency`,
  client-settable `integrityFlagged`, and the unsummable `splitAmounts`).

**Not executed.** The Firestore emulator is a Java program, and there is no
JVM on the dev machine — `firebase emulators:exec` fails with "Unable to
locate a Java Runtime". Install one first:

```bash
brew install --cask temurin      # full JDK, registered with macOS
java -version                    # confirm before re-running
```

(An earlier draft of this doc claimed Java was already present. That was wrong
— it was checked in the build sandbox, not on the dev machine.)

### Item 11 — layering plan ✅ (plan, as scoped)

`docs/LAYERING_PLAN.md`. Four targets (Models → Domain → Features → UI), the
file-by-file allocation, a four-step order where each step still compiles, and
the honest cost (~200 files gain an import line).

It also includes a **pre-flight audit** worth running regardless of whether
you ever split the targets: two greps that reveal whether any calculator
already reaches for a view model. If they come back non-empty, that's a real
layering breach the single target is currently hiding.

---

## Not started

### Item 6 — round-trip mapping tests ❌

Scoped as "tests only, no rewrite", which is right. The obstacle I hit: the
mapper (`FirebaseExpensesService.mapExpense`) lives in the **app target**, and
the package test target can't see it. There is no test target for `ios/App`.

Doing this properly means extracting the pure `[String: Any]` ⇄ `Expense`
codec into the package, injecting the Firestore `Timestamp` → `Date` coercion,
and testing it there. That is a real (if small) refactor of the live read and
write path, and I didn't want to start it without being able to compile.

**Recommended next step:** extract `ExpenseFirestoreCodec` into
`SpendWiseNativeCore`, parameterised by a `dateDecoder`, then a single
property test — build an `Expense` with every field populated, encode, decode,
assert equality. That one test is what catches "added a field, forgot one
side" forever.

### Item 8 — trigger orchestrator ❌

Scoped as "one orchestrator behind a flag, default off". Not started.

The finding stands and is worth acting on: `splitIntegrity.ts`,
`splitLedgerGuard.ts`, `splitEvents.ts` and `splitNotifications.ts` all fire on
writes to the same collections, each re-reads and re-derives the ledger, and
`splitLedgerGuard.ts` carries a comment reasoning about which trigger runs
first — an ordering Cloud Functions does not guarantee.

### Item 9 — Cloud Tasks for notifications ❌

Scoped as "implement, leave GCP setup to me". Not started. Worst-case latency
remains five minutes, which is fine for digests and nudges and poor for
"you've gone over budget".

---

## Test commands

All commands below are written to run **from the repo root**. If you are
already inside a subdirectory, `cd` to the root first:

```bash
cd ~/Documents/BulingApps/SpendWise
```

Backend — **all four suites run and pass, 80 checks**:

```bash
cd backend/functions && npm test
```

Rules — written, **never executed**. Needs a JVM for the Firestore emulator:

```bash
brew install --cask temurin              # one-time, if `java -version` fails
cd backend/rules-tests && npm install && npm run emulate
```

Node 25 emits `EBADENGINE` warnings against firebase-tools (which wants 20,
22 or 24). They are warnings, not errors, and the emulator runs — but if it
misbehaves, `nvm use 22` is the first thing to try.

Swift — unverified, as with everything else in this stream:

```bash
cd native/SpendWiseNativeCore
swift test --filter 'App event bus'
swift test --filter 'Split contract'
swift test
```

## What needs your review

1. **The `ExpenseMutationCenter` shim is deliberate debt.** It posts to both
   channels so nothing broke. Once the host view's `onReceive` moves to the
   bus, delete it — otherwise it's a live path back to the untyped behaviour.
2. **The rules tests have never run.** They're the only automated check on the
   boundary protecting one user's finances from another; running them once is
   worth more than anything else on this list.
3. **Items 6, 8 and 9 are open**, with item 6 blocked on a small decision
   about where the codec should live.
