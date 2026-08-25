# Architecture work: items 1–4

What landed for items 1–4 of `ARCHITECTURE_IMPROVEMENTS.md`, what changed
behaviourally, and what still needs a decision.

**None of this has been compiled.** It was written without a Swift
toolchain, so treat the first `swift test` run as part of the review.

---

## Item 4 — one durable queue, one snapshot cache

**New:** `Sources/SpendWiseNativeCore/Storage/OfflineWriteQueue.swift`,
`Storage/SnapshotCache.swift`
**Rewired:** `OfflineExpenseMutationQueue`, `SplitWriteQueue`,
`DashboardSnapshotCache`, `SplitSnapshotCache` — all four keep their exact
public APIs and became thin faces over the generic types. No call site
changed.

### The bug this fixes

`OfflineExpenseMutationQueue` wrote its file with `.completeFileProtection`,
so a background launch on a locked device could not read it — and it treated
"cannot read" as "empty". The next save then wrote `[]` straight over the
user's parked mutations. `SplitWriteQueue` already guarded against this. The
shared queue takes the stronger behaviour everywhere:

- unreadable ≠ empty; persisting is blocked while the file is unreadable
- a later successful load merges disk with memory, so neither side is lost
- storage is protected until first unlock, not while locked

### Deliberate asymmetry, worth knowing

`enqueue` does **not** roll back when a write to disk fails — the entry stays
in memory so it can still flush this session, because dropping it would lose
the user's change outright. `remove` and `clear` **do** roll back, so a
failed flush can never make the app believe an entry is gone while it is
still on disk. This mirrors what the expense queue already did.

### New behaviour

`SnapshotCache` purges a snapshot that fails to decode instead of leaving it
to fail forever. A snapshot written by an older model shape now costs one
slow launch rather than every launch.

---

## Item 1 — live reads for personal expenses

**New:** `Sources/SpendWiseNativeCore/Services/LiveQuery.swift`
**Changed:** `ServiceProtocols.swift`, `SplitService.swift`,
`FirebaseExpensesService.swift`, `DashboardViewModel`,
`ExpensesFeatureViewModel`

`ExpensesService` gained `observeExpenses(userId:month:onUpdate:onError:)`
with a **default implementation returning nil**, following the pattern Split
already used. Every existing conformer — in-memory stores, previews, test
stubs — compiles untouched and keeps its one-shot behaviour.

`SplitRealtimeSubscription` now refines the app-wide `LiveSubscription`. It
adds no requirements, so existing conformers are unaffected.

### What changes for the user

A Plaid bank import writes into `users/{uid}/expenses` server-side. Until
now the app could not see that until something forced a reload. Home and the
expenses list now update on their own, as does a change made on another
device.

### Wiring

Both view models start the feed at the end of a **successful load**, so every
existing caller — first appear, month switch, manual refresh — gets it with
no host changes. `AppContainer.stopLiveUpdates()` is called on sign-out.

### Things to look at in review

- **Mapping was deduplicated.** `FirebaseExpensesService.mapExpense` is now
  the single document → `Expense` conversion, shared by the one-shot read and
  the listener. Previously it was inline in one place only.
- **The listener query is `whereField("month").order(by: "date")`** — byte
  for byte the query the one-shot read already uses, so no new Firestore
  index is required.
- **Load/listener race.** A listener update always applies; a `load` result
  applies only if its request id is still current. Two paths writing the
  same state, both from server truth, so the worst case is a redundant
  repaint — but it is an asymmetry, not an accident.
- **Offline overlay.** On the expenses screen, every live snapshot is
  re-merged with anything still parked in the offline queue, so a snapshot
  that predates a parked change cannot erase it. Home has no such overlay and
  relies on Firestore's latency compensation including local pending writes.
- **A dropped feed sets `liveErrorMessage`, not `errorMessage`.** Losing the
  listener degrades the screen to pull-to-refresh, which is where it was
  before, and is not worth an error banner over real content.

### Not done

Budget and goals still use one-shot reads. They are only ever written by the
user on-device, so the value is much lower; the protocol hook is the same
shape when you want it.

---

## Item 2 — composition root and router

**New:** `App/AppServices.swift`, `App/AppContainer.swift`,
`App/AppRouter.swift` (all in the package, so all testable)
**Changed:** `NativeAppHostView.swift`

`NativeAppHostView.init` went from ~95 lines of service selection and view
model construction to ~25. The Firebase-vs-prototype choice now lives in one
`makeServices()` function; `AppContainer` builds the object graph from the
resulting protocols.

The view still holds each view model in `@State`, initialised from the
container, so the 2,700 lines of body below it refer to them by the same
names as before.

### The router

Seven independent `@State private var showX = false` booleans became one
`AppRouter.Sheet?`. Nothing previously stopped two being true at once, and
when that happened SwiftUI presented one and silently dropped the other.

All 32 call sites were converted mechanically:
`showX = true` → `router.present(.x)`, `.sheet(isPresented: $showX)` →
`.sheet(isPresented: sheetBinding(.x))`.

### Things to look at in review

- **Sheet handoff timing changed.** The composer → trip composer handoff was
  `showEntryComposer = false; showTripComposer = true` in one tick. It is now
  a dismiss followed by a present on a single value. The end state is the
  same and cannot land in "neither is showing", but the presentation
  animation may differ. Worth one manual pass.
- **`dismiss(_:)` is targeted.** A sheet's `onDismiss` can fire after its
  successor is already up; dismissing by identity means a late callback
  cannot close the new sheet.
- **Sign-out now calls `router.reset()`**, so a sheet can no longer survive
  a sign-out and sit over the auth screen.
- **`router.selectedTab` and `router.pendingSplitGroupId` are not yet
  wired** — the view still owns its own `@State` for those. They are tested
  and ready; migrating them is a follow-up, and `reset()` covering them is
  harmless in the meantime.

---

## Item 3 — SplitLedger extracted

**New:** `Features/Split/SplitLedger.swift`
**Changed:** `SplitViewModel.swift`

Per the scope chosen: the ledger only. `expenses`, `settlements`,
`changeEvents` and the revision counter moved into a pure value type,
together with the ordering and merge rules. `SplitViewModel` stores one
`ledgerStore` and exposes the three collections as read-only computed
properties, so **no view changed**.

`SplitViewModel.mergeLiveDelivery` still exists with its original signature —
existing tests call it — and now delegates to `SplitLedger`.

### Why this is safe to land uncompiled

The forwarding properties are **get-only**. Any mutation site that was missed
in the conversion is a compile error, not a silent behaviour change. All 34
were converted; the compiler will confirm.

### Things to look at in review

- **`ledgerRevision` is now computed** as `ledgerStore.revision &+
  groupsRevision`. `groups` was bumping the same counter and is not part of
  the ledger value, so it keeps its own. Both are monotonic and both are
  observed, so the only question ever asked of the sum — "same as last
  time?" — still answers correctly.
- **Named `ledgerStore`, not `ledger`.** Four methods bind a local `ledger`
  for one group's pairwise debt map, which is an unrelated thing. The
  property is named to avoid shadowing them.
- **Two call sites now use the ledger's own operations** rather than
  hand-rolled sequences: the group live snapshot (`replaceGroup`) and group
  deletion (`removeGroup`). Both preserve the previous semantics including
  the retained-records grace window; `replaceGroup` additionally dedupes,
  which the inline version did not.

### Not done

Friends, groups, member profiles and the sync coordinator are still in
`SplitViewModel`. It is ~2,900 lines minus the ledger. The four-way split
remains available.

---

## Running the tests

```bash
cd native/SpendWiseNativeCore && swift test
```

Or in Xcode: select the `SpendWiseNativeCore` scheme and ⌘U.

Just the new suites:

```bash
cd native/SpendWiseNativeCore
swift test --filter 'Offline write queue'
swift test --filter 'Snapshot cache'
swift test --filter 'Live expenses'
swift test --filter 'App router'
swift test --filter 'App container'
swift test --filter 'Split ledger'
```

The app target (`NativeAppHostView`, `FirebaseExpensesService`) is not
covered by the package tests — it needs a build:

```bash
xcodebuild -project ios/App/App.xcodeproj -scheme App \
  -destination 'platform=iOS Simulator,name=iPhone 15' build
```

Backend is untouched by this work, but for completeness:

```bash
cd backend/functions && npm test
```

## New test files

| File | Covers |
| --- | --- |
| `Tests/…/Storage/OfflineWriteQueueTests.swift` | unreadable-store protection, recovery merge, dedupe, owner isolation, write-failure rollback |
| `Tests/…/Storage/SnapshotCacheTests.swift` | ownership scoping, corrupt-blob purge, size cap, sign-out clearing |
| `Tests/…/Services/LiveExpensesTests.swift` | opt-out default, server push, deletion propagation, offline overlay, month switching, teardown |
| `Tests/…/App/AppRouterTests.swift` | one-sheet-at-a-time, targeted dismissal, deep-link single consumption, reset |
| `Tests/…/App/AppContainerTests.swift` | full graph over fakes, optional backends, live-feed teardown |
| `Tests/…/Split/SplitLedgerTests.swift` | ordering, dedupe, revision, live-merge contract, group scoping, upsert |
