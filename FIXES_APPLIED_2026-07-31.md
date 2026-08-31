# Fixes Applied — 2026-07-31

Branch: `fix/ledger-and-security-audit-2026-07` (created; **not committed** — see *Before you commit*)

Addresses everything reported in `AUDIT_2026-07-30.md` and
`docs/ledger-verification/TWO_PARTY_MONEY_RULES.md`.

---

## Before you commit

Two things need your hands, both pre-existing conditions of the repo:

**1. A stale git lock.** `.git/index.lock` is dated 30 Jul 18:55 — it predates
this session, no git process is running, and my sandbox has no permission to
delete it. Nothing could be staged until it goes:

```bash
rm -f .git/index.lock
```

**2. The working tree was already dirty.** Files I never touched
(`config/plaid.ts`, `middleware/errorHandler.ts`, `BudgetViewModel.swift`,
`.github/workflows/ci.yml`, the compiled `backend/functions/lib/**`, and more)
had uncommitted edits before I started. **Do not `git add -A`** — you'd sweep
those into this commit. Stage only the files listed under *Files changed*.

```bash
git status                      # confirm what else is dirty and why
swift build && swift test       # in native/SpendWiseNativeCore — see caveat below
```

---

## The build was already broken — and CI could not have been passing

Discovered while trying to run the verification step. **None of this came from
the audit work**; all of it is in `HEAD` or in uncommitted working-tree changes.

**1. The package claimed macOS support it never had.** `Package.swift` declared
`.macOS(.v26)`, but the code is iOS-only: `FinanceKit`, `ActivityKit`,
`.listStyle(.insetGrouped)`, `.listSectionSpacing`,
`.navigationTransition(.zoom:)` — every one marked
`@available(macOS, unavailable)`. `swift build` on a Mac targets macOS by
default, so it could never compile. CI ran exactly `swift build && swift test`,
so **that job has been failing, not passing**. Verified these lines exist in the
last commit, untouched.

- Fixed: dropped `.macOS` from `Package.swift`; CI now runs
  `xcodebuild test -destination 'platform=iOS Simulator,name=iPhone 16'`.
- Also corrected `#if canImport(ActivityKit)` → `#if os(iOS)` in four files.
  `canImport` was the wrong question: ActivityKit *does* import on macOS, but
  its `ActivityAttributes` protocol is unavailable there.

**2. An incomplete refactor in the working tree.** `AppEventBus.swift` and
`SplitLedger.swift` are untracked — new, never committed — and the migration was
half-done:

- `SplitViewModel.expenses` / `.changeEvents` became computed read-only views
  onto `ledgerStore`, but lines 280 and 2084 still assigned to them directly.
  Now routed through `ledgerStore` (2084 uses `upsert` so canonical ordering is
  reapplied rather than trusting a stale index).
- `ExpenseMutationCenter.post` was nonisolated but called `@MainActor`
  `AppEventBus.post`. Marked `@MainActor` — verified all 13 call sites are
  already main-actor, so no caller changed. Chosen over an async hop so the
  typed bus and the legacy NotificationCenter post stay ordered.

**3. CI's own structural check had a false positive.** The brace counter wasn't
string-aware, so a valid fixture like `writeRaw("{not json at all", to: file)`
in `OfflineWriteQueueTests.swift` read as an unclosed brace. It now strips
string literals and comments first. Re-run locally: **280 files, all balanced.**

---

## Verification status — read this

| Layer | Status |
|---|---|
| TypeScript (backend) | ✅ `tsc --noEmit` clean; **58/58** assertions pass (`npm test`) |
| Firestore / Storage rules | ⚠️ Brace-balanced and reviewed; **not** run against the rules emulator |
| Swift (client + tests) | ❌ **Not compiled.** No Swift toolchain in my environment |
| Ledger simulations | ✅ Both green after fixes (~120k scenarios) |

**The Swift changes have never been compiled.** That includes the
`SharedActionQueue` rewrite, which is the code that stops users' offline
entries being lost. Your CI (`swift build && swift test` on macos-15) is the
first thing that will actually check them. Treat a green CI run as a
precondition for merging, not a formality.

The new backend tests were checked to **fail against the old code** before
being accepted — a test that only passes proves nothing. Verified for F1, H3
and M3.

---

## What changed

### High

**H1 — App Check.** Left **disabled**, per your call. Added a prominent warning
block at `middleware/appCheck.ts` and a `console.warn` on every skipped
request, so the gap shows up in Cloud Logging instead of only in a comment.
Enable when the App Check client build is broadly live.

**H2 — Integrity triggers had no retry.** Added `retry: true` to
`validateSplitExpenseIntegrity` and `guardSettlementDuplicates`. These are the
only enforcement of "shares reconcile with the amount" (rules can't sum a map),
so a single dropped invocation left a forged document permanently unvalidated.

**H3 — Departed-member debt was deletable.** `ledgerIsSettled` computed the
"seat at the table" set inside the `simplifyDebts` branch only. If both sides of
an open debt left a group, the pairwise branch saw no current member, declared
the ledger settled, and the cascade **hard-deleted** it. The set is now computed
once for both branches. *Test: `ledgerFixes.test.ts` → H3.*

**F1 — Duplicate participant broke double-entry.** `participants` is an array,
`splitAmounts` is a map, so a repeated uid charged the payer's side twice and
the victim's side once — the two devices disagreed (100 vs 50). Fixed by
normalising at both decode boundaries (`FirestoreHelpers.mapSplitExpense`,
`groupLedgerBalance.applyExpenseToNets`), plus the missing dedupe in
`updateExpense`. *Tests: `ledgerFixes.test.ts` → F1, `LedgerInvariantTests`.*

### Medium

**M1 — Cascade could manufacture phantom balances.** `cleanupDeletedGroupLedger`
is `retry: true` but deletes `splitExpenses` before `settlements`. Dying between
the two left a ledger that re-scanned as *unsettled*, so the retry took the
preserve branch and orphaned the settlements as standalone credits. The verdict
is now recorded to `ledgerCascadeDecisions/{groupId}` **before** any mutation,
and retries replay it rather than re-judging a half-mutated ledger.

**M2 — Backdating defeated the duplicate guard.** Rules now pin
`createdAt == request.time` on settlement create (clients already send
`serverTimestamp()`, so no break), and the guard uses `event.time` rather than
the document's own claim.

**M3 — Real repeat payments were suppressed.** The signature is now
`(from, to, amount, currency, scope, note)`. Two £20 payments described
differently are no longer collapsed into one; identical undescribed ones still
are. Note comparison ignores case and padding. *Test: 6 assertions.*

**M4 — No recourse on a bill you paid.** `splitExpenses` delete now allows
`createdBy` **or** `paidBy`, mirroring the settlements rule.

**M5 — Profile photos were listable.** `allow read` granted `list`, exposing
every uid via `listAll()`. Split into `allow get` / `allow list: if false`.

**M6 — publicProfiles was dumpable.** Split into `get` plus `list` capped at
`request.query.limit <= 20`. Friend search (which asks for 8) is unaffected.
⚠️ This raises the cost of enumeration; it does not eliminate it. Full closure
means moving name search behind a backend endpoint, as `lookup-email` already
is.

**M7 — Rate limiter was per-instance.** Replaced the in-memory `Map` with a
Firestore transaction keyed `(bucket, uid, window)`, so the quota is global.
Fails **open** on datastore errors — deliberate: this is a cost guard, not an
authorization control. Needs a TTL policy on `rateLimits.expiresAt`.
*Test: 5 keying assertions.*

**M8 — Due notifications could starve.** `limit(100)` was applied before the
`sendAt` filter with no ordering, so with >100 future-dated items a due one
might never appear. Now filtered and ordered in the query. Composite index
added. Verified both writers always set `sendAt`, so nothing is stranded.

**M9 — Widget↔app queue.** Rewritten: file-coordinated storage in the App Group
container (`NSFileCoordinator` is a real cross-process lock; the old
`DispatchQueue` only ordered work within one process) and a two-phase drain —
`drain()` → `acknowledge(ids)` / `release(ids)`. Entries survive a crash
mid-apply. Includes migration of anything left in the old UserDefaults blob.
*Tests: 15 cases including crash, partial success, sign-out, migration.*

**M9b — Idempotency, so recovery can't duplicate.** Two-phase draining is
at-least-once by design: an entry that was saved but not yet acknowledged comes
back around. Initially nothing deduped it — `draft()` dropped the payload id, so
a recovered entry became a brand-new expense. Closed in three steps:

- `ExpenseDraft.idempotencyKey` added (nil for in-app drafts).
- `QuickEntryPayload.draft()` carries the queue id into it.
- `ExpensesFeatureViewModel.addExpense` uses `draft.idempotencyKey ?? UUID()`
  as the expense id.

Writes already go to `.document(expense.id).setData(...)`, so a repeat
submission now **overwrites the same document**. Verified the local path is
idempotent too — `mergeOrAppend` replaces by id rather than appending — and an
offline replay carries the same stable id. Acknowledgement was also moved from
the end of the drain loop to immediately after each save, so an interrupted
drain can't re-apply earlier successes.
*Tests: 4 new cases pinning key stability, distinctness, survival across a
released retry, and that in-app drafts carry no key.*

⚠️ This changed `SharedActionQueue`'s public API (`drain()` now returns
`ClaimedAction` values). The pre-existing `QuickEntry/SharedActionQueuesTests.swift`
was updated to match — it would otherwise have failed to compile in CI.

**M10 — Unbounded hourly device scan.** Now cursor-paginated.

### Low

- **L4** Support tickets use the **verified** token email; a differing submitted
  address is kept as `claimedEmail` rather than acted on.
- **L5** `lookup-email` reads `publicProfiles`, not the private `users` doc — it
  was returning "SpendWise user" with no photo for real accounts.
- **L6** Removed the client-writable `?? data.userId` push-target fallback.
- **F2** One shared `settlementDust` constant; the planner no longer admits
  positions at 0.005 and discards them at 0.01.

### Deliberately not done

**L8 (unbounded group fields).** A `hasOnly` allow-list on `splitGroups` needs
the complete field set. I could see `name, memberUids, memberNames, createdBy,
createdAt, currency, coverEmoji, coverPhotoURL, budget, kind, updatedAt, status,
closedAt, closedBy, simplifyDebts` plus mute/dates/planned-costs referenced only
in comments. An incomplete list silently breaks legitimate writes, which is
worse than the problem. Needs someone who knows the full schema.

---

## Files changed

**Rules & config:** `backend/firestore.rules`, `backend/storage.rules`,
`backend/firestore.indexes.json`, `backend/functions/package.json`,
`native/SpendWiseNativeCore/Package.swift`

**Backend:** `splitIntegrity.ts`, `splitLedgerGuard.ts`,
`utils/groupLedgerBalance.ts`, `index.ts`, `middleware/{rateLimit,auth,appCheck}.ts`,
`routes/{split,support}.ts`

**Client:** `FirestoreHelpers.swift`, `NativeAppHostView.swift`,
`SpendWiseWidgetIntents.swift`, `SharedActionQueues.swift`,
`SplitViewModel.swift`, `SplitBalanceCalculator.swift`, `WidgetDataWriter.swift`

**New tests:** `backend/functions/src/utils/ledgerFixes.test.ts` (21),
`Tests/.../Split/LedgerInvariantTests.swift` (10 properties),
`Tests/.../Storage/SharedActionQueueTests.swift` (15)

**Updated tests:** `Tests/.../QuickEntry/SharedActionQueuesTests.swift`
(migrated to the new queue API + 4 idempotency cases)

**Also changed for M9b:** `Features/Expenses/ExpenseDraft.swift`,
`Features/Expenses/ExpensesFeatureViewModel.swift`,
`Features/QuickEntry/SharedActionQueues.swift`

---

## Deploy order

The rules and the code are coupled — deploy in this order:

1. **Composite index first.** `firebase deploy --only firestore:indexes`, and
   wait for it to build. M8's query fails until it exists.
2. **Functions.** `firebase deploy --only functions`.
3. **Rules.** `firebase deploy --only firestore:rules,storage`.
   The `createdAt == request.time` pin means settlement writes from a client
   that doesn't send `serverTimestamp()` will start failing — current clients
   do, but confirm before shipping.
4. **TTL policy** on `rateLimits.expiresAt` (Firebase console), or those
   documents accumulate.
5. **App** — only after CI is green.

## Still open

- **App Check** stays off until you enable it.
- **R12/R13 remain load-bearing and untested by CI.** Adding a `.limit` to the
  `splitExpenses` or `settlements` listener, or dispatching the two settlement
  slices separately, would silently delete money. The simulations document this;
  no automated test pins it.
- **L8** as above.
