# Item 11 — splitting the package into enforced layers

A plan, not a change. You chose "write the plan, don't execute" because doing
it blind means adding `import` lines to ~200 files I cannot compile; the
compiler should be the one telling you which ones.

The goal: today the layering is a promise. Nothing stops a SwiftUI view
calling `FirebaseExpensesService`, or a calculator reaching for the network.
Splitting into targets makes the shortcut a build error instead of a code
review note.

---

## The target graph

`SpendWiseNativeCore` becomes four targets, each depending only on the one
above it:

```
SpendWiseModels      no dependencies
   ↑
SpendWiseDomain      depends on Models
   ↑
SpendWiseFeatures    depends on Domain
   ↑
SpendWiseUI          depends on Features
```

`SpendWiseShared` (widget/App Intents payloads) stays as it is — it is already
separate and depends on nothing.

The app target (`ios/App`) keeps depending on everything, because that is
where Firebase lives and where the composition root assembles the graph.

### What goes where

| Target | Contents | Rule it enforces |
| --- | --- | --- |
| `SpendWiseModels` | `Models/*` (Expense, MonthlySummary, BudgetData, SavingsGoal, RecurringRule, Category, UserProfile…), `Features/Split/SplitModels.swift`, `Features/Split/SplitLedger.swift`, `Utilities/MonthKeyFormatter.swift`, `MonthKeyNavigator`, `SupportedCurrencies` | A model cannot reference a service, a calculator, or a view |
| `SpendWiseDomain` | every calculator (`ExpenseSummaryCalculator`, `BudgetSpendingCalculator`, `SplitBalanceCalculator`, `SettlementSuggestionCalculator`, `CashflowCalculator`, `UpcomingBillsCalculator`, `StreakCalculator`, `SpendingHeatmapCalculator`, `SplitAllocation`), `Storage/*`, `Services/ServiceProtocols.swift`, `Services/LiveQuery.swift`, `Services/AppEventBus.swift`, `Services/NetworkMonitor.swift` | Pure logic and protocol definitions. **Cannot import a view model.** This is the layer that makes "calculators never touch the network" true rather than aspirational |
| `SpendWiseFeatures` | every `*ViewModel`, `AppContainer`, `AppRouter`, `AppStateStore`, `AppBootstrapper`, the notification schedulers | Coordination. Cannot import SwiftUI views |
| `SpendWiseUI` | everything under `UI/`, `Features/*/…View.swift` | Presentation only. Cannot be imported by anything below it |

### The one that will fight you

`Features/Split/` is currently a single directory holding models
(`SplitModels`, `SplitLedger`, `SplitAllocation`), domain logic
(`SplitBalanceCalculator`, `GroupSummaryCalculator`, `GroupPulseCalculator`),
a view model (`SplitViewModel`), and storage (`SplitWriteQueue`,
`SplitSnapshotCache`). It spans all four layers. Split it by layer, not by
feature — the directory name stays, the files move to different targets.

---

## Doing it, in an order where each step compiles

Do **not** do this in one commit. Each step below leaves the project building.

**Step 1 — `SpendWiseModels` (lowest risk, do it alone first).**
Add the target to `Package.swift`, move the model files, make
`SpendWiseNativeCore` depend on it, and add `import SpendWiseModels` wherever
the compiler complains. Because everything already depends on models, this is
purely additive: nothing that compiled stops compiling.

Expect ~150 files to need one import line. Xcode's error list is the worklist.

**Step 2 — `SpendWiseDomain`.**
Move the calculators and `Storage/`. This is where you will find the real
violations: any calculator that turns out to reference a view model or a
service implementation cannot move until that reference is broken. Those are
exactly the layering breaches this exercise exists to surface — treat each one
as a finding, not an obstacle.

`Services/ServiceProtocols.swift` moving down here is what stops a view model
inventing its own network call.

**Step 3 — `SpendWiseFeatures` and `SpendWiseUI`.**
The remainder splits between them. The test target splits too:
`SpendWiseDomainTests` (all the money math — the fastest and most valuable
suite, now runnable without building any UI) and `SpendWiseFeaturesTests`.

**Step 4 — delete the umbrella.**
`SpendWiseNativeCore` becomes an empty target that re-exports the four, or is
removed entirely and the app imports the four directly. Keeping it as a
re-export shim (`@_exported import`) means the app target needs no changes at
all; removing it is cleaner but touches `ios/App`.

---

## Cost, honestly

- **~200 files gain an import line.** Mechanical, and the compiler generates
  the list for you.
- **Build time improves meaningfully.** At 72k lines, editing a view currently
  recompiles the calculators. After the split it doesn't.
- **The money tests get faster**, because `SpendWiseDomainTests` stops
  depending on SwiftUI.
- **One real risk:** a cycle you don't discover until step 2 — e.g. a
  calculator that reads a view model's cached state. If you hit one, that is a
  design problem the current single target was hiding.

## Do this first

Before starting, run the dependency audit — it tells you how much of step 2
is going to fight:

```bash
# calculators that reference a view model (should be zero)
grep -rn "ViewModel" native/SpendWiseNativeCore/Sources/SpendWiseNativeCore/Utilities/ \
  native/SpendWiseNativeCore/Sources/SpendWiseNativeCore/Features/*/[A-Z]*Calculator.swift

# anything in Models/ that imports SwiftUI or references a service
grep -rln "import SwiftUI\|Service" native/SpendWiseNativeCore/Sources/SpendWiseNativeCore/Models/
```

If both come back empty, the split is mechanical. If they don't, the output is
your real worklist and it is worth fixing regardless of whether you ever split
the targets.
