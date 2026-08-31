# Split "One Ledger" Audit — inventory of independent money computations

Invariant: for any (group, viewer, currency), every surface showing money derives from the
`SplitViewModel` engine — `pairwiseLedger(for:)` → `memberNets` / `simplifiedDebts` /
`ledgerParticipants` → `openDebts(in:)` / `isGroupSettled`. A group's semantics
(`simplifyDebts`: net-graph vs pairwise) must be respected by every caller, per currency,
never mixed.

## Offenders found (what each computes → engine replacement)

### Inside SplitViewModel.swift (forks of its own engine)

1. `groupNet(_:currentUid:)` (L455) — viewer's group net via `groupBalanceMap` →
   `SplitBalanceCalculator.balances`, which **sums across currencies** and **ignores
   simplifyDebts**. Callers: group header hero (SplitGroupViews L811), Split home group
   cards (NativeSplitView L1010), Trip Live Activity snapshot (SplitGroupViews L1821).
   → Replace with new `groupNetsByCurrency(_:currentUid:)` derived from the viewer's
   edges of `openDebts(in:)`.

2. `groupBalanceMap(_:currentUid:)` (L878) — raw calculator over group docs. → Delete.

3. `groupBalances(_:currentUid:)` non-simplified branch (L476) — direct
   `SplitBalanceCalculator.balancesByCurrency` call; numerically equal to the engine for
   pairwise groups but a second implementation. → Both branches derive from
   `openDebts(in:)` viewer edges (`viewerEdgeBalances`).

4. `recomputeBalances(currentUid:)` (L361) — hybrid: calculator over "pairwise" docs +
   engine edges for simplified groups. Docs are classified by a local `staysPairwise`
   instead of the group's own debt view. → All groups contribute viewer edges of
   `openDebts(in:)`; the calculator remains only for ad-hoc (nil-group) and orphaned-group
   docs, preserving prior behavior for docs whose group is unknown.

5. `scopedNet(with:currentUid:scope:currency:)` (L2006) — simplified scopes read the
   engine, pairwise/nil scopes read the calculator directly. → New
   `scopedNetsByCurrency(with:currentUid:scope:)`: group scopes read `openDebts` edges,
   nil/orphan scope reads pairwise docs; `scopedNet` becomes a thin wrapper.

6. `balanceBreakdown(with:currentUid:)` (L2101) — per-scope calculator; **leaks pairwise
   slices for simplified groups**, so friend-detail slices don't sum to the hero balance.
   → Rebuild on `scopedNetsByCurrency`.

7. `balanceExplanation(with:...)` friend-level (`includeAllScopes: true`, L2127) — lists
   raw pairwise docs from ALL scopes, including simplified groups: **pairwise math under a
   net headline** (KNOWN OFFENDER: the "Why?" sheet). → New
   `friendBalanceExplanation(with:currentUid:currency:)`: pairwise docs for pairwise/ad-hoc
   scopes + one `.netEdge` line per simplified group (the viewer's edge), summing exactly
   to the on-screen balance. The scoped pairwise variant stays for pairwise group rows;
   `groupNetExplanation` stays for simplified group rows.

### Outside the view model

8. `CloseTripSheet.unsettled` (L40–60) — its own per-member nets via the calculator:
   **ignores simplifyDebts** (and could disagree with `isGroupSettled` for pairwise
   groups: a pairwise ring nets to zero per member yet the group is unsettled).
   KNOWN OFFENDER (Close Trip gate). → Gate boolean = `viewModel.isGroupSettled(group)`;
   gate rows = `viewModel.openDebts(in: group)`.

9. `GroupSummaryCalculator.statement` `unsettled` (L159–170) — per-member calculator loop,
   pairwise-only semantics, single-currency slice. → `statement` becomes pure formatting;
   the unsettled line is injected by the engine (`openDebts` total in the statement
   currency) via `SplitViewModel.groupUnsettledTotal(_:in:)`.

10. `GroupSummaryCalculator.summarize` (L76) — sums each expense's `settlementAmount`
    into ONE total stamped with the group currency even when settlement currencies differ
    (KNOWN OFFENDER: currency-blind totals). → Totals/per-member restricted to the
    summary currency bucket; foreign buckets surfaced as `otherCurrencyTotals`, never
    mis-summed.

11. `SettleUpSheet.liveNet` (L52, L57) — `?? rows.first` fallback could hand back ANOTHER
    currency's net for legacy rows (KNOWN OFFENDER). → Fallback matches only rows whose
    stored currency is empty.

12. Group header hero (SplitGroupViews `heroContent` L811) — formats the cross-currency
    `groupNet` sum in the group currency. → Per-currency stack from
    `groupNetsByCurrency`.

13. Split home group cards (NativeSplitView `groupCard` L1010) — same `groupNet` sum,
    formatted in the group currency (KNOWN OFFENDER: group rows in group currency).
    → Largest per-currency net in its OWN currency, "settled" iff no open edges.

14. Trip Live Activity snapshot (SplitGroupViews L1815) — `groupNet` cross-currency sum
    shown beside a group-currency total. → The group-currency bucket from
    `groupNetsByCurrency` (the card speaks one currency).

### Verified already on the engine (no change)

- Delete-group guard (`deleteGroup` → `isGroupSettled`), remove-member guard
  (`memberHasOpenBalanceInGroup`), Who-owes-who card + "All square" badge
  (`openDebts`/`isGroupSettled` via `groupLedgerSnapshot`), home "Settle Up" rail
  (`suggestedSettlements` ← `friendBalances`, engine-published after fix #4),
  friend hero/cards (`currencyBalances` ← `friendBalances`), simplified-group "Why?"
  (`groupNetExplanation`), group settle rows (`groupSuggestedSettlements` ←
  `groupBalances` after fix #3), SettleUpSheet live nets (via `groupBalances` /
  `friendBalances`).
- Widgets (`WidgetDataWriter`) carry no Split balances; `TripPulseData` is never
  constructed in this package.
- `GroupPulseCalculator` / `FriendshipStory` are spend analytics (no owed/settled math);
  noted, unchanged in this pass.

## Test plan (OneTruthTests)

Fixtures: pairwise group, simplified group, multi-currency group, ghost-member group,
fully-settled ring. Asserts: `isGroupSettled == openDebts.isEmpty` (simplified) and
consistency for pairwise; home rail suggestions vanish exactly when every group settles;
friend balances = Σ viewer's group edges + ad-hoc pairwise; simplified groups never leak
pairwise rows to `groupBalances`, `balanceBreakdown`, `friendBalances`, or explanations;
explanation lines sum to the balance on screen; Close Trip gate == `isGroupSettled`.
