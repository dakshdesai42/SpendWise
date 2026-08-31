# Architecture improvements

Written 2026-07-30, against the tree as it stands. Ordered by leverage, not
by effort. Every item names the files it touches so it can be picked up
independently.

> **Status:** items 1–4 are implemented. See `ARCHITECTURE_CHANGELOG.md` for
> what landed, the behavioural changes worth reviewing, and what was
> deliberately left for a follow-up. Items 5–11 are untouched.

The starting point is good: the protocol/implementation split is real, the
calculators are pure and well tested (12k lines of Swift tests), and the
offline story is deliberate rather than bolted on. Most of what follows is
about *consistency* — several good ideas exist in exactly one feature and
nowhere else.

---

## 1. Real-time is only real in Split

**What's there.** `SplitService` exposes `observeUserSplitData` and
`observeGroupActivity`, and `SplitViewModel` keeps a per-user listener alive
so bills, payments, groups and friend requests stay current across members
and across devices with no pull-to-refresh.

Personal data does none of this. `FirebaseExpensesService`,
`FirebaseBudgetService`, `FirebaseGoalsService` and `FirebaseRecurringService`
are all one-shot `getDocuments`, and every mutation is followed by a manual
reload. `NativeAppHostView` contains ~39 refresh `Task`s to compensate.

**Why it matters.**

- Two devices on the same account drift until something forces a reload.
- Server-side writes are invisible until a manual refresh — and the server
  *does* write to your expenses (Plaid import via `services/plaidSync.ts`).
  A bank transaction can land and not appear.
- Write-then-reload is two round trips where a listener needs zero.

**Suggestion.** Add one abstraction, `LiveQuery<T>`, next to the existing
protocols in `Services/ServiceProtocols.swift`:

```swift
public protocol LiveQuery<Element>: Sendable {
    associatedtype Element: Sendable
    var stream: AsyncStream<[Element]> { get }
    func cancel()
}

public protocol ExpensesService {
    func observeExpenses(userId: String, month: String) -> any LiveQuery<Expense>
}
```

Implement once over `addSnapshotListener` in `FirestoreHelpers.swift` (the
listener plumbing is already there, used nine times for Split), then let
each view model consume a stream instead of calling `load()`. Deletes the
reload-after-write pattern and most of the refresh `Task`s in the host view.

Do it feature by feature — expenses first, since that's the one the server
writes to.

---

## 2. The composition root is a 2,781-line SwiftUI view

`ios/App/App/NativeAppHostView.swift` currently owns:

- construction of every service and every view model (~30 `@State` properties)
- all navigation and sheet-presentation flags
- the cross-feature glue (personal ↔ split reconciliation, wallet inbox,
  merchant drill-down)
- and the actual layout

That means none of the wiring can be exercised without SwiftUI, and every
new feature widens the same file.

**Suggestion.** Three pieces:

- `AppContainer` — a plain (non-View) type that builds services and view
  models from a config. Testable, previewable, and the natural home for the
  fakes currently in `NativePreviewServices.swift`.
- `AppRouter` — an `@Observable` holding the navigation and sheet state (the
  ~15 `show*` booleans and the `*Target` optionals). Booleans become one
  `enum Route`, which kills the "two sheets at once" class of bug outright.
- `NativeAppHostView` — renders the router's state and nothing else.

`AppBootstrapper` and `StartupCoordinator` already do part of this; the
container is where they belong.

---

## 3. `SplitViewModel` is a god object

2,943 lines, 65 stored properties, and thirteen `MARK` sections covering
friends, groups, member profiles, the activity feed, roster and settings,
Splitwise import, planned costs, shared expenses, settling, and offline trip
mode. It is the single hardest file in the repo to change safely.

**Suggestion.** Split along the seams the `MARK`s already draw:

| New type | Owns |
| --- | --- |
| `SplitLedgerStore` | expenses, settlements, change events, `ledgerRevision`, derived balances |
| `SplitFriendsStore` | friend edges, requests, profiles |
| `SplitGroupsStore` | groups, roster, settings, mute state |
| `SplitSyncCoordinator` | the two live subscriptions, reconnect backoff, offline queue flush |

The balance math is already outside the view model
(`SplitBalanceCalculator`, `GroupSummaryCalculator`, `GroupPulseCalculator`)
— that's the model to follow. Keep a thin `SplitViewModel` facade over the
four stores if it avoids touching all of `NativeSplitView` and
`SplitGroupViews` at once.

---

## 4. Cross-cutting mechanisms are implemented twice each

| Concern | Implementations |
| --- | --- |
| Offline write queue | `OfflineExpenseMutationQueue`, `SplitWriteQueue` |
| Disk snapshot cache | `DashboardSnapshotCache`, `SplitSnapshotCache`, `StartupSnapshot` |
| Notification scheduling | four schedulers under `Features/Notifications` plus `BudgetAlertNotificationScheduler` and `BillReminderNotificationScheduler` |

These are correctness-critical and subtly different. `SplitWriteQueue`, for
instance, has a `diskUnreadable` guard that refuses to persist when the
on-disk queue existed but couldn't be read — protecting parked offline bills
from being destroyed by a background wake before first unlock. That guard is
a genuinely good idea, and it does not exist in
`OfflineExpenseMutationQueue`.

**Suggestion.** Extract `OfflineWriteQueue<Payload: Codable & Identifiable>`
and `SnapshotCache<Value: Codable>` as generic actors, port the strongest
version of each guard into them, and make both features consumers. One place
to reason about idempotency, file protection, and ordering.

---

## 5. Untyped cross-feature events

`ExpenseMutationCenter` posts through `NotificationCenter` with the payload
in `object` and an `as?` cast on the way out — no compile-time guarantee
that anyone handles a new case. The personal ↔ split bridge is a separate
mechanism again: an `onSplitRecordChanged` closure that
`NativeAppHostView` assigns.

**Suggestion.** One typed `AppEventBus` (`AsyncStream<AppEvent>` with an
exhaustive enum) replacing both. The bridge stops being a closure the host
has to remember to wire, and `switch` exhaustiveness tells you at compile
time who needs updating when a case is added.

---

## 6. `FirestoreHelpers.swift` has become a junk drawer

1,356 lines holding field coercion, eleven `getDocuments` calls, nine
listeners, and shared mapping. Meanwhile `FirebaseExpensesService` maps
~25 fields of `Expense` by hand, twice (read and write), with no compiler
check that the two halves agree or that they match `firestore.rules`.

**Suggestion.**

- Split into `FirestoreCodec` (scalar coercion), `LiveQuery` plumbing (see
  §1), and per-domain mappers (`ExpenseMapper`, `RecurringMapper`, …).
- Move mapping to `Codable` with an explicit `CodingKeys` where the field
  names differ. Round-trip tests then become one line per model, and drift
  between the read and write paths becomes impossible.

---

## 7. The same rules are written three times, in three languages

The shape of a split expense is encoded independently in Swift
(`SplitModels.swift`), TypeScript (`splitIntegrity.ts`,
`groupLedgerBalance.ts`) and rules DSL (`firestore.rules`, which checks that
shares sum to the total). The month-key format, category ids and default
categories are similarly duplicated.

**Correction (2026-07-30):** an earlier draft of this section said the rules
check that shares sum to the total. They do not — `firestore.rules` never
reads `splitAmounts`. That check lives in the `validateSplitExpenseIntegrity`
trigger (`splitIntegrity.ts`), which runs *after* the write and flags the doc;
flagged docs are then dropped by both the client decoder and the server
balance mirror. The rules validate the top-level `amount`, the participant
count, and the FX rate only. That makes the three-way drift risk higher, not
lower, since the only share validation is asynchronous.

**Suggestion.** Pick one source of truth and generate the rest, or — cheaper
and nearly as effective — write contract tests: a fixture set of documents
(valid and invalid) that is asserted against the Swift model, the TS
validator, *and* the rules via `@firebase/rules-unit-testing`. Any of the
three drifting then fails CI.

---

## 8. Backend: the split triggers each re-derive the ledger

`splitIntegrity.ts`, `splitLedgerGuard.ts`, `splitEvents.ts` and
`splitNotifications.ts` all react to writes on the same collections and each
re-reads and re-derives state. `groupLedgerBalance.ts` is the only shared
domain util — and, tellingly, the only file with a test.

There's also an ordering assumption in the code: `splitLedgerGuard.ts`
carries a comment about which trigger runs first. Cloud Functions gives no
ordering guarantee between separate triggers on the same document.

**Suggestion.**

- Extract `backend/functions/src/ledger/` as a domain module (validate,
  derive balances, apply settlement) and have every trigger call into it.
- Collapse the several triggers on `splitExpenses` into one orchestrator so
  the order is explicit and you pay one invocation per write rather than
  three or four.
- Lean on `splitEvents` as the single append-only event log; notifications
  and integrity both become consumers of it rather than peers.

---

## 9. Notification latency is up to five minutes

`deliverQueuedPushNotifications` in `index.ts` runs on a five-minute
schedule and sweeps `notificationQueue`. Fine for a weekly digest, poor for
"you just went over budget" or a bill due today.

**Suggestion.** Cloud Tasks with a per-notification `scheduleTime`, which
fires at the actual moment instead of at the next sweep, and scales without
the `limit(100)` batch ceiling. Keep the cron as a safety net for anything
that failed.

---

## 10. Test coverage is lopsided

Swift: 59 test files, ~12,000 lines. Backend: one file
(`groupLedgerBalance.test.ts`). Firestore rules: none — despite being the
actual security boundary, and despite `SECURITY_AUDIT_2026-07.md` treating
them as such.

There's also no `emulators` block in `backend/firebase.json`, so there's no
local harness to write those tests against.

**Suggestion.** Add the emulator config, then a rules test suite first
(cheapest, highest value: prove a non-member cannot read a group's expenses,
prove shares must sum), then trigger tests against the emulator.

---

## 11. One target, so the layering is convention only

`SpendWiseNativeCore` is a single SPM target. The layering described in the
3D map — screens → view models → protocols → Firebase — is real but
unenforced: nothing stops a view importing a service, or a calculator
reaching for the network.

**Suggestion.** Split into targets and let the compiler enforce it:

```
SpendWiseModels    (Expense, SplitModels, Category — no dependencies)
SpendWiseDomain    (calculators, queues, caches — depends on Models)
SpendWiseFeatures  (view models — depends on Domain)
SpendWiseUI        (views — depends on Features)
```

Free side effect: touching a view stops recompiling the calculators, which
matters at 72k lines.

---

## Suggested order

**Now (small, unblocks the rest)**

1. Emulator config + rules tests (§10)
2. Generic `OfflineWriteQueue` / `SnapshotCache`, porting the stronger
   guards (§4)
3. `AppContainer` extraction from `NativeAppHostView` (§2, first half)

**Next (the big correctness win)**

4. `LiveQuery` for expenses, then budgets and goals (§1)
5. `AppRouter` and route enum (§2, second half)
6. Split `SplitViewModel` into stores (§3)

**Then**

7. Backend `ledger/` module and trigger consolidation (§8)
8. Codable mapping + contract tests across the three languages (§6, §7)
9. SPM target split (§11)
10. Cloud Tasks for notifications (§9)

Items 1–3 are independent of everything else and safe to do in any order.
Item 4 is the one that changes how the app *feels*.
