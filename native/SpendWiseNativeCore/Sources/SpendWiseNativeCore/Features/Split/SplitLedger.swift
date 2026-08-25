import Foundation

// MARK: - SplitLedger
//
// The shared ledger as a value: every bill, every payment, and the
// server-authored amendment slips that explain edits and deletions.
//
// This is the first piece carved out of `SplitViewModel`, which had grown to
// ~2,900 lines and 65 stored properties covering friends, groups, member
// profiles, the activity feed, roster settings, Splitwise import, planned
// costs, settling and offline trip mode. The ledger is the part everything
// else derives from, so it moves first.
//
// Two things make it worth its own type:
//
//   1. `revision` bumps on ANY mutation, which is how the activity feed and
//      other derived caches know they are stale. When that bump lived in a
//      `didSet` on three separate properties, adding a fourth collection
//      meant remembering to write the same line again.
//   2. The merge rules — dedupe by id, newest first, and the live-delivery
//      contract — are the code most likely to break silently. Here they are
//      pure functions over a value, testable without a view model, a
//      service, or a main actor.

public struct SplitLedger: Sendable {

    // MARK: Storage
    //
    // Property observers keep `revision` honest no matter how a collection is
    // mutated — assignment, append, removeAll, in-place sort.

    public var expenses: [SplitExpense] = [] {
        didSet { revision &+= 1 }
    }
    public var settlements: [SplitSettlement] = [] {
        didSet { revision &+= 1 }
    }
    /// Server-authored amendment slips (edits, deletions, group closures).
    public var changeEvents: [SplitChangeEvent] = [] {
        didSet { revision &+= 1 }
    }

    /// Monotonic counter, bumped by every mutation. Derived caches compare
    /// against it rather than recomputing. Wraps deliberately (`&+=`): only
    /// equality is ever asked of it.
    public private(set) var revision: Int = 0

    public init(
        expenses: [SplitExpense] = [],
        settlements: [SplitSettlement] = [],
        changeEvents: [SplitChangeEvent] = []
    ) {
        self.expenses = expenses
        self.settlements = settlements
        self.changeEvents = changeEvents
        // Construction is not a mutation.
        self.revision = 0
    }

    public var isEmpty: Bool {
        expenses.isEmpty && settlements.isEmpty && changeEvents.isEmpty
    }

    // MARK: Canonical ordering

    /// De-duplicates by id, keeping the FIRST occurrence, then orders
    /// newest-first. First-wins matters: callers put the authoritative copy
    /// (a fresh server delivery) at the front and the older copy behind it.
    public static func canonical<T: Identifiable & SplitTimestamped>(_ items: [T]) -> [T] {
        var seen = Set<T.ID>()
        var result: [T] = []
        result.reserveCapacity(items.count)
        for item in items where seen.insert(item.id).inserted {
            result.append(item)
        }
        return result.sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: The live-merge contract
    //
    // A live query re-delivers the COMPLETE current answer for its slice, but
    // the ledger also holds records from other sources: whole-room group
    // pulls, offline-parked writes, optimistic inserts still confirming.
    //
    //   • fresh WINS for every id it carries, so edits land
    //   • an id the query USED to deliver but no longer does was deleted or
    //     de-scoped, so it must vanish
    //   • an id from another source, never in the live set, SURVIVES
    //   • the result is de-duped and newest-first

    public struct LiveMergeResult<T: Identifiable & SplitTimestamped> {
        public let merged: [T]
        /// The id coverage of this delivery — what the next delivery will be
        /// diffed against.
        public let liveIds: Set<T.ID>
    }

    public static func mergeLiveDelivery<T: Identifiable & SplitTimestamped>(
        fresh: [T],
        existing: [T],
        previouslyLiveIds: Set<T.ID>
    ) -> LiveMergeResult<T> {
        let freshIds = Set(fresh.map(\.id))
        var merged = fresh
        merged.append(contentsOf: existing.filter {
            !freshIds.contains($0.id) && !previouslyLiveIds.contains($0.id)
        })
        return LiveMergeResult(merged: Self.canonical(merged), liveIds: freshIds)
    }

    // MARK: Mutations

    /// Inserts or replaces by id, keeping newest-first order.
    public mutating func upsert(expense: SplitExpense) {
        expenses = Self.canonical([expense] + expenses)
    }

    public mutating func upsert(settlement: SplitSettlement) {
        settlements = Self.canonical([settlement] + settlements)
    }

    public mutating func removeExpense(id: String) {
        guard expenses.contains(where: { $0.id == id }) else { return }
        expenses.removeAll { $0.id == id }
    }

    public mutating func removeSettlement(id: String) {
        guard settlements.contains(where: { $0.id == id }) else { return }
        settlements.removeAll { $0.id == id }
    }

    /// Replaces everything belonging to one group, leaving other groups and
    /// ad-hoc records untouched. `retained` covers records the caller knows
    /// the snapshot cannot see yet — parked offline writes, mainly.
    public mutating func replaceGroup(
        _ groupId: String,
        expenses freshExpenses: [SplitExpense],
        settlements freshSettlements: [SplitSettlement],
        retainedExpenses: [SplitExpense] = [],
        retainedSettlements: [SplitSettlement] = []
    ) {
        let otherExpenses = expenses.filter { $0.groupId != groupId }
        expenses = Self.canonical(freshExpenses + retainedExpenses + otherExpenses)

        let otherSettlements = settlements.filter { $0.groupId != groupId }
        settlements = Self.canonical(freshSettlements + retainedSettlements + otherSettlements)
    }

    /// Drops a group's records entirely — the group was deleted or the user
    /// left it.
    public mutating func removeGroup(_ groupId: String) {
        expenses.removeAll { $0.groupId == groupId }
        settlements.removeAll { $0.groupId == groupId }
    }

    /// Wholesale replacement, used when hydrating from a disk snapshot.
    public mutating func replaceAll(
        expenses freshExpenses: [SplitExpense],
        settlements freshSettlements: [SplitSettlement],
        changeEvents freshEvents: [SplitChangeEvent]? = nil
    ) {
        expenses = Self.canonical(freshExpenses)
        settlements = Self.canonical(freshSettlements)
        if let freshEvents {
            changeEvents = freshEvents
        }
    }
}
