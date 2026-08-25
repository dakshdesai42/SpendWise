import Foundation
import Observation

// MARK: - SplitViewModel
//
// Drives the Split screen: friends, shared expenses, settlements, and the
// derived balances. All mutations are optimistic-free (write → reload) to
// keep the first version simple and consistent with the web app.

@MainActor
@Observable
public final class SplitViewModel {
    /// Every friend edge, including pending requests. Use `acceptedFriends`
    /// for anything that grants access (groups, expense participants).
    public private(set) var friends: [SplitFriend] = []
    /// The bills, payments and amendment slips, plus the ordering and merge
    /// rules that govern them. Extracted to `SplitLedger` — see that file
    /// for why. Internal so the view model can mutate it; the three
    /// collections below stay the public, read-only face the views already
    /// use, so no call site outside this type changed.
    ///
    /// Named `ledgerStore`, not `ledger`, deliberately: several methods bind
    /// a LOCAL `ledger` for one group's pairwise debt map, which is a
    /// different thing entirely.
    var ledgerStore = SplitLedger()

    public var expenses: [SplitExpense] { ledgerStore.expenses }
    public var settlements: [SplitSettlement] { ledgerStore.settlements }
    /// Server-authored amendment slips (edits, deletions, closures).
    public var changeEvents: [SplitChangeEvent] { ledgerStore.changeEvents }
    /// Groups this user muted push notifications for.
    public private(set) var mutedGroupIds: Set<String> = []
    public private(set) var groups: [SplitGroup] = [] {
        didSet { groupsRevision &+= 1 }
    }
    /// Groups are not part of the ledger value, but the activity feed is
    /// invalidated by them too, so they carry their own counter and
    /// `ledgerRevision` combines the two. Observed, not ignored: views that
    /// read `ledgerRevision` must still redraw when a group changes.
    private var groupsRevision: Int = 0

    public private(set) var isLoading = false
    public private(set) var errorMessage: String?

    /// CACHE HONESTY: non-nil while the tab is painting from a disk
    /// snapshot the network hasn't reconfirmed yet — the value is when that
    /// snapshot was saved. The UI shows a quiet "as of" stamp; a fully
    /// successful refresh clears it.
    public private(set) var cachedPaintSavedAt: Date?

    /// Settle surfaces stop stale writes with words BEFORE calling the VM
    /// (vanished balance, flipped direction). Same banner channel as the
    /// VM's own errors, without opening the setter wide.
    public func presentGuardMessage(_ message: String) {
        errorMessage = message
    }

    /// Personal↔Split bridge lifecycle hook. Fired AFTER a split expense is
    /// edited or deleted, so the host can reconcile any personal expense
    /// linked via `splitExpenseId`: (splitExpenseId, userId, newShare).
    /// `newShare` nil means the split record is gone (or the user is no
    /// longer part of it) → unlink the personal expense so budgets count
    /// the full amount again. Non-nil means refresh the stored share.
    @ObservationIgnored public var onSplitRecordChanged: ((String, String, Decimal?) async -> Void)?

    // Derived
    /// One entry per (friend, settlement currency). A friend you owe in two
    /// currencies appears as two entries — balances are never summed across
    /// currencies without a live cross-rate.
    public private(set) var friendBalances: [FriendBalance] = []
    /// Cross-currency sums, correct when only one currency is in play; for
    /// multicurrency the per-currency maps below are the source of truth.
    public private(set) var totalOwedToYou: Decimal = 0
    public private(set) var totalYouOwe: Decimal = 0
    /// Currency → total owed to you / total you owe, across all friends.
    public private(set) var owedByCurrency: [String: Decimal] = [:]
    public private(set) var oweByCurrency: [String: Decimal] = [:]

    private let service: SplitService
    private let makeId: () -> String
    @ObservationIgnored private var groupRealtimeSubscription: SplitRealtimeSubscription?
    /// EVERYTHING LIVE: one per-user subscription keeps the whole tab
    /// current — bills, payments, groups, friend requests — without
    /// pull-to-refresh, across members AND across this account's devices.
    @ObservationIgnored private var userRealtimeSubscription: SplitRealtimeSubscription?
    @ObservationIgnored private var userRealtimeUserId: String?
    /// Doc-id coverage of the last live delivery, per merged domain. A
    /// listener's fresh array replaces exactly what that query previously
    /// delivered — docs from OTHER sources (whole-room group pulls,
    /// offline-parked writes, optimistic inserts still in flight) survive
    /// the swap, and server-side deletions actually disappear.
    @ObservationIgnored private var liveExpenseIds: Set<String> = []
    @ObservationIgnored private var liveSettlementIds: Set<String> = []
    public private(set) var liveGroupId: String?
    public private(set) var groupLiveError: String?
    /// Bounded auto-reconnect attempts for a dropped live listener, so a
    /// transient blip heals itself silently instead of nagging the user.
    private var liveReconnectAttempts = 0

    public init(
        service: SplitService,
        makeId: @escaping () -> String = { UUID().uuidString },
        writeQueue: SplitWriteQueue,
        snapshotStore: SnapshotStore
    ) {
        self.service = service
        self.makeId = makeId
        self.writeQueue = writeQueue
        self.snapshotStore = snapshotStore
    }

    /// Where the Split tab's cold-launch snapshot lives. Injected rather than
    /// defaulted to `.shared` so a test cannot paint from — or overwrite —
    /// another test's cache. See `AppContainer` for the production wiring.
    @ObservationIgnored private let snapshotStore: SnapshotStore

    // MARK: - Offline trip mode

    /// Docs that exist locally but haven't reached the server yet — logged
    /// on a plane, a beach, a basement. They wear a "will sync" badge and
    /// survive refreshes and snapshot merges until the flush lands them.
    public private(set) var pendingSyncIds: Set<String> = []
    @ObservationIgnored private var memoryOnlySyncIds: Set<String> = []

    let writeQueue: SplitWriteQueue   // internal for @testable relaunch tests
    private var lastFlushAttempt = Date.distantPast

    public func isPendingSync(_ id: String) -> Bool {
        pendingSyncIds.contains(id)
    }

    /// Whether a failed write should be parked and replayed rather than
    /// rolled back. Delegates to `BackendFailureClassifier`, which decides on
    /// status codes alone — this used to match English words in
    /// `localizedDescription`, so on a non-English device an ordinary offline
    /// failure read as a permanent rejection and the write was discarded.
    private func isLikelyOfflineError(_ error: Error) -> Bool {
        BackendFailureClassifier.isTransient(error)
    }

    /// Parks a write for retry and keeps an accepted local doc alive with a
    /// badge. The result distinguishes durable storage from process memory.
    private func parkOffline(
        userId: String,
        write: SplitPendingWrite
    ) async -> OfflineQueueEnqueueResult {
        let result = await writeQueue.enqueue(write)
        switch result {
        case .persisted, .alreadyDurable:
            pendingSyncIds.insert(write.id)
            memoryOnlySyncIds.remove(write.id)
        case .memoryOnly:
            pendingSyncIds.insert(write.id)
            memoryOnlySyncIds.insert(write.id)
        case .rejected:
            pendingSyncIds.remove(write.id)
            memoryOnlySyncIds.remove(write.id)
        }
        SyncStatusCenter.shared.reportPendingOffline(
            await writeQueue.pendingCount(userId: userId),
            memoryOnlyCount: memoryOnlySyncIds.count,
            domain: "split"
        )
        return result
    }

    /// Pushes queued writes to the server, oldest first. Stops at the first
    /// offline-class failure (still no signal); a permanent rejection rolls
    /// that doc back with words — late, but honest.
    public func flushPendingWrites(userId: String, force: Bool = false) async {
        guard force || Date().timeIntervalSince(lastFlushAttempt) > 5 else { return }
        lastFlushAttempt = Date()
        let pending = await writeQueue.pending(userId: userId)
        guard !pending.isEmpty else {
            if !pendingSyncIds.isEmpty { pendingSyncIds = [] }
            memoryOnlySyncIds = []
            SyncStatusCenter.shared.reportPendingOffline(
                0, memoryOnlyCount: 0, domain: "split"
            )
            return
        }
        memoryOnlySyncIds.formIntersection(pending.map(\.id))

        for write in pending {
            do {
                try await SyncStatusCenter.shared.track {
                    if let expense = write.expense {
                        try await service.addSplitExpense(expense)
                    } else if let settlement = write.settlement {
                        try await service.addSettlement(settlement)
                    }
                }
                await writeQueue.remove(ids: [write.id])
                pendingSyncIds.remove(write.id)
                memoryOnlySyncIds.remove(write.id)
            } catch {
                if isLikelyOfflineError(error) {
                    break   // still offline; keep the rest parked
                }
                // Permanent rejection (rules, deleted group): honest rollback.
                await writeQueue.remove(ids: [write.id])
                pendingSyncIds.remove(write.id)
                memoryOnlySyncIds.remove(write.id)
                ledgerStore.expenses.removeAll { $0.id == write.id }
                ledgerStore.settlements.removeAll { $0.id == write.id }
                recomputeBalances(currentUid: userId)
                errorMessage = Self.userFacingMessage(from: error)
            }
        }
        SyncStatusCenter.shared.reportPendingOffline(
            await writeQueue.pendingCount(userId: userId),
            memoryOnlyCount: memoryOnlySyncIds.count,
            domain: "split"
        )
    }

    /// Re-injects parked docs into the local ledger after a server load —
    /// a refresh must never make an unsynced bill vanish.
    private func rehydratePendingWrites(userId: String) async {
        let pending = await writeQueue.pending(userId: userId)
        pendingSyncIds = Set(pending.map(\.id))
        memoryOnlySyncIds.formIntersection(pendingSyncIds)
        for write in pending {
            if let expense = write.expense, !expenses.contains(where: { $0.id == expense.id }) {
                ledgerStore.expenses.insert(expense, at: 0)
            }
            if let settlement = write.settlement, !settlements.contains(where: { $0.id == settlement.id }) {
                ledgerStore.settlements.insert(settlement, at: 0)
            }
        }
        SyncStatusCenter.shared.reportPendingOffline(
            pending.count,
            memoryOnlyCount: memoryOnlySyncIds.count,
            domain: "split"
        )
    }

    deinit {
        groupRealtimeSubscription?.cancel()
        userRealtimeSubscription?.cancel()
    }

    /// Ends the signed-in user's Split session without deleting their
    /// durable offline writes. Call this on sign-out before another account
    /// can reuse the long-lived view model.
    public func resetSession() {
        // Invalidate callback guards before cancelling. A backend that races
        // one final delivery during cancellation cannot repopulate old data.
        userRealtimeUserId = nil
        liveGroupId = nil

        groupRealtimeSubscription?.cancel()
        groupRealtimeSubscription = nil
        userRealtimeSubscription?.cancel()
        userRealtimeSubscription = nil

        liveExpenseIds = []
        liveSettlementIds = []
        groupLiveError = nil
        liveReconnectAttempts = 0

        friends = []
        groups = []
        ledgerStore.replaceAll(expenses: [], settlements: [], changeEvents: [])
        mutedGroupIds = []
        memberProfiles = [:]
        searchResults = []
        isSearching = false

        friendBalances = []
        totalOwedToYou = 0
        totalYouOwe = 0
        owedByCurrency = [:]
        oweByCurrency = [:]

        // This is only the on-screen badge. The SplitWriteQueue itself is
        // deliberately untouched so its owner can recover those writes.
        pendingSyncIds = []
        memoryOnlySyncIds = []
        SyncStatusCenter.shared.reportPendingOffline(
            0, memoryOnlyCount: 0, domain: "split"
        )

        isLoading = false
        errorMessage = nil
        cachedPaintSavedAt = nil
        lastLoadAt = .distantPast
        lastLoadedUserId = nil
        lastFlushAttempt = .distantPast
        reportedSymmetryBreaks = []
        cachedActivityFeed = []
        cachedActivityFeedRevision = -1
        recentlyDeletedIds = [:]
        netSettlementHealAttempts = []
        inFlightExpenseSubmissions = []
    }

    // MARK: - Loading

    private var lastLoadAt = Date.distantPast
    private var lastLoadedUserId: String?

    /// `force: false` is the tab-appear path: skips the full fan-out (five
    /// per-user queries + two per group + flush) when data is under 30s old.
    /// Explicit refreshes, sign-ins, and tests keep the default and always
    /// hit the network. The live listener covers changes in between.
    public func load(userId: String, force: Bool = true) async {
        guard !userId.isEmpty else { return }
        if !force,
           lastLoadedUserId == userId,
           Date().timeIntervalSince(lastLoadAt) < 30 {
            return
        }
        lastLoadAt = Date()
        lastLoadedUserId = userId

        // LIVE FROM THE FIRST LOAD: the per-user stream starts alongside the
        // pull, so anything that lands after this snapshot — another member's
        // bill, a settle recorded on your other phone — appears on screen the
        // moment the server sees it. The pulls below remain the backstop.
        startUserRealtime(userId: userId)

        // INSTANT PAINT: on a cold open the tab has nothing yet — hydrate the
        // last session from disk so groups, balances and activity draw
        // immediately while the network refresh runs behind the sync strip.
        if friends.isEmpty, groups.isEmpty, expenses.isEmpty, settlements.isEmpty,
           let cached = SplitSnapshotCache.load(userId: userId, store: snapshotStore) {
            friends = cached.friends
            groups = cached.groups
            ledgerStore.expenses = cached.expenses
            ledgerStore.settlements = cached.settlements
            mutedGroupIds = Set(cached.mutedGroupIds)
            recomputeBalances(currentUid: userId)
            // Stamp the paint with the snapshot's REAL age — cleared only
            // once the network confirms everything on screen is current.
            cachedPaintSavedAt = cached.savedAt
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        // Each source loads independently (still in parallel): one failing
        // query must not blank the whole tab or flash an error over a
        // perfectly fine empty state. Failures keep whatever we already had.
        async let loadedFriends = service.friends(userId: userId)
        async let loadedExpenses = service.splitExpenses(userId: userId)
        async let loadedSettlements = service.settlements(userId: userId)
        async let loadedGroups = service.groups(userId: userId)
        // Amendment history is best-effort — a missing index or cold start
        // must never block the ledger itself.
        async let loadedEvents = service.changeEvents(userId: userId)

        var anyFailure = false
        if let value = try? await loadedFriends { friends = value } else { anyFailure = true }
        if let value = try? await loadedGroups { groups = value } else { anyFailure = true }
        // `changeEvents` is now a read-only view onto `ledgerStore` (see the
        // property at the top of this type) — writes go to the store itself.
        if let value = try? await loadedEvents { ledgerStore.changeEvents = value }
        if let muted = try? await service.mutedGroupIds(userId: userId) {
            mutedGroupIds = Set(muted)
        }

        // THE LEDGER MOVES AS ONE, OR NOT AT ALL.
        //
        // Bills and payments are two halves of the same arithmetic. Applying
        // one without the other computes balances from fresh payments against
        // a stale bill list — a WRONG number about money owed, shown with
        // nothing but a "pull to refresh" note under it. That is worse than
        // showing the previous answer for a few more seconds.
        //
        // So: both or neither. A partial ledger keeps the last coherent one
        // and reports the failure.
        let freshExpenses = try? await loadedExpenses
        let freshSettlements = try? await loadedSettlements
        if let freshExpenses, let freshSettlements {
            ledgerStore.replaceAll(expenses: freshExpenses, settlements: freshSettlements)
        } else {
            anyFailure = true
        }

        // Group ledger pulls fail quietly per group (the tab still paints),
        // but a miss there is STILL a failed load — it must poison the
        // cache-save below, or a group's missing history becomes "fresh".
        let ledgerFailure = await hydrateGroupLedgers()
        anyFailure = anyFailure || ledgerFailure
        await rehydratePendingWrites(userId: userId)
        recomputeBalances(currentUid: userId)
        errorMessage = anyFailure
            ? "Some shared expenses couldn't load. Pull to refresh to try again."
            : nil
        await flushPendingWrites(userId: userId)
        recomputeBalances(currentUid: userId)

        // Persist the freshest ledger for the next cold launch. Skip on ANY
        // failed fetch so a half-empty screen never becomes the cached one —
        // and only then does the "as of" stamp come down, because only then
        // is what's on screen confirmed current.
        if !anyFailure {
            SplitSnapshotCache.save(
                userId: userId,
                friends: friends,
                groups: groups,
                expenses: expenses,
                settlements: settlements,
                mutedGroupIds: Array(mutedGroupIds),
                store: snapshotStore
            )
            cachedPaintSavedAt = nil
        }
    }

    /// THE LEDGER LAW: one id, one doc, counted once — whichever source
    /// delivered it (per-user query, group query, live snapshot, offline
    /// queue). First occurrence wins; duplicates can never double a balance.
    private static func dedupedById<T: Identifiable>(_ items: [T]) -> [T] {
        var seen = Set<T.ID>()
        return items.filter { seen.insert($0.id).inserted }
    }

    /// ONE CENTER: per-user queries only see docs the user is on, but a
    /// group is a whole room — its balances, statement, and close gate need
    /// EVERY bill and payment, including ones between other members. Pull
    /// each group's complete ledger and merge it into the single arrays
    /// every surface computes from.
    private struct GroupLedgerFetch: Sendable {
        let expenses: [SplitExpense]
        let settlements: [SplitSettlement]
        /// True when either query for this group failed — the merge keeps
        /// what we had, but the load must NOT be treated as complete.
        let failed: Bool
    }

    /// Returns true if any group's ledger pull failed (partial data).
    @discardableResult
    private func hydrateGroupLedgers() async -> Bool {
        // Only groups that actually NEED a full pull: active ones always,
        // and closed ones only if we've never loaded their ledger (a closed
        // trip's numbers are frozen — re-fetching them every launch is pure
        // waste). This trims the N+1 to the groups that can still change.
        let alreadyHave = Set(expenses.map(\.groupId) + settlements.map(\.groupId))
        let targets = groups.filter { !$0.isClosed || !alreadyHave.contains($0.id) }
        guard !targets.isEmpty else { return false }

        // Bounded concurrency: fan the per-group queries out in windows of 4
        // instead of one-at-a-time (latency) or all-at-once (radio storm).
        var fetched: [GroupLedgerFetch] = []
        let window = 4
        var index = 0
        while index < targets.count {
            let slice = targets[index ..< min(index + window, targets.count)]
            let results = await withTaskGroup(of: GroupLedgerFetch?.self) { group -> [GroupLedgerFetch] in
                for target in slice {
                    let id = target.id
                    group.addTask { [service] in
                        async let e = try? await service.groupExpenses(groupId: id)
                        async let st = try? await service.groupSettlements(groupId: id)
                        let fetchedExpenses = await e
                        let fetchedSettlements = await st
                        return GroupLedgerFetch(
                            expenses: fetchedExpenses ?? [],
                            settlements: fetchedSettlements ?? [],
                            failed: fetchedExpenses == nil || fetchedSettlements == nil
                        )
                    }
                }
                var out: [GroupLedgerFetch] = []
                for await result in group { if let result { out.append(result) } }
                return out
            }
            fetched.append(contentsOf: results)
            index += window
        }

        var mergedExpenses = expenses
        var mergedSettlements = settlements
        for result in fetched {
            mergedExpenses.append(contentsOf: result.expenses)
            mergedSettlements.append(contentsOf: result.settlements)
        }
        ledgerStore.expenses = Self.dedupedById(mergedExpenses).sorted { $0.createdAt > $1.createdAt }
        ledgerStore.settlements = Self.dedupedById(mergedSettlements).sorted { $0.createdAt > $1.createdAt }
        return fetched.contains { $0.failed }
    }

    private func recomputeBalances(currentUid: String) {
        // ONE SEMANTICS PER GROUP, on every surface. A simplified group
        // settles by person-level nets, so it publishes its net-graph
        // transfers here — the same rows its own screen shows. Deriving
        // pairwise balances from those docs resurrected the Thailand ring
        // at Split home: "Settle Up" listed $2,111 of transfers between
        // people whose groups all said "Settled up", because the ring nets
        // to zero but never cancels pairwise.
        // EVERY group contributes the viewer's edges of ITS OWN debt view
        // (net graph when simplified, pairwise otherwise) — the exact rows
        // that group's screen shows, via the ONE engine. The calculator
        // remains only for docs with no group semantics: ad-hoc friend
        // splits (nil group) and orphaned docs whose group is unknown
        // (which read pairwise, exactly as before).
        let knownGroupIds = Set(groups.map(\.id))
        func isAdHoc(_ groupId: String?) -> Bool {
            guard let groupId else { return true }
            return !knownGroupIds.contains(groupId)
        }

        var byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: currentUid,
            expenses: expenses.filter { isAdHoc($0.groupId) },
            settlements: settlements.filter { isAdHoc($0.groupId) }
        )

        // Positive = the friend owes you, matching the calculator's
        // convention.
        for group in groups {
            for debt in openDebts(in: group) {
                if debt.fromUid == currentUid {
                    byCurrency[debt.currency, default: [:]][debt.toUid, default: 0] -= debt.amount
                } else if debt.toUid == currentUid {
                    byCurrency[debt.currency, default: [:]][debt.fromUid, default: 0] += debt.amount
                }
            }
        }
        var balances: [FriendBalance] = []
        var owed: [String: Decimal] = [:]
        var owe: [String: Decimal] = [:]
        for (currency, map) in byCurrency {
            for (uid, net) in map {
                // Cross-group dust: edges from different groups can cancel
                // to ~zero — a zero row is not a balance.
                guard Self.magnitude(net) >= Self.dust(currency) else { continue }
                balances.append(FriendBalance(
                    friendUid: uid,
                    displayName: displayName(for: uid),
                    netBalance: net,
                    currency: currency
                ))
                if net > 0 {
                    owed[currency, default: 0] += net
                } else if net < 0 {
                    owe[currency, default: 0] += -net
                }
            }
        }
        friendBalances = balances.sorted {
            abs(($0.netBalance as NSDecimalNumber).doubleValue) > abs(($1.netBalance as NSDecimalNumber).doubleValue)
        }
        owedByCurrency = owed
        oweByCurrency = owe
        totalOwedToYou = owed.values.reduce(0, +)
        totalYouOwe = owe.values.reduce(0, +)

        auditDoubleEntrySymmetry(currentUid: currentUid)
    }

    /// DOUBLE-ENTRY TRIPWIRE: what I say you owe me must be EXACTLY what you
    /// say I owe you — for every counterpart, every currency, over the same
    /// docs. Every ledger-corruption bug this app has ever shipped
    /// (double-counted payments, one-sided FX, currency mixing) breaks this
    /// symmetry first.
    ///
    /// In DEBUG it asserts, stopping the developer at the recompute that
    /// introduced the break. In RELEASE it emits telemetry (once per
    /// distinct break, throttled) instead of crashing — so the thing that
    /// quietly flipped a balance now shows up in analytics the same day
    /// rather than in a user's screenshot weeks later.
    @ObservationIgnored private var reportedSymmetryBreaks: Set<String> = []

    private func auditDoubleEntrySymmetry(currentUid: String) {
        let mine = SplitBalanceCalculator.balancesByCurrency(
            currentUid: currentUid, expenses: expenses, settlements: settlements
        )
        for (currency, map) in mine {
            for (counterpartUid, net) in map {
                let theirs = SplitBalanceCalculator.balancesByCurrency(
                    currentUid: counterpartUid, expenses: expenses, settlements: settlements
                )[currency]?[currentUid] ?? 0
                let drift = abs(((net + theirs) as NSDecimalNumber).doubleValue)
                guard drift >= 0.02 else { continue }
                #if DEBUG
                assertionFailure(
                    "Ledger symmetry broken with \(counterpartUid) in \(currency): mine \(net), theirs \(theirs)"
                )
                #else
                // De-dup so one persistent break doesn't flood analytics.
                let key = "\(counterpartUid)|\(currency)"
                if reportedSymmetryBreaks.insert(key).inserted {
                    AnalyticsTracker.shared.track(.splitLedgerAnomaly(
                        kind: "double_entry_asymmetry", currency: currency
                    ))
                }
                #endif
            }
        }
    }

    /// All currency balances with this friend (one per non-zero currency),
    /// largest first — for friend rows that may span multiple currencies.
    public func currencyBalances(with friendUid: String) -> [FriendBalance] {
        friendBalances.filter { $0.friendUid == friendUid }
    }

    public func displayName(for uid: String) -> String {
        if let friend = friends.first(where: { $0.friendUid == uid }) {
            return friend.displayName
        }
        // Live profile (fetched for group members) beats denormalized names.
        if let profile = memberProfiles[uid] {
            return profile.displayName
        }
        // Group members who aren't direct friends — denormalized names.
        for group in groups {
            if let name = group.memberNames[uid] {
                return name
            }
        }
        return "Friend"
    }

    /// Display-safe name when rendering a relationship/group screen.
    /// "You" is a view concern, not data: old groups may have stored the
    /// creator as literal "You", which made other members see two "You"s.
    public func displayName(for uid: String, currentUserId: String) -> String {
        guard uid != currentUserId else { return "You" }
        let name = displayName(for: uid).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.caseInsensitiveCompare("you") == .orderedSame ? "Friend" : (name.isEmpty ? "Friend" : name)
    }

    // MARK: - Groups

    /// Your net inside one group, PER CURRENCY (positive = the group owes
    /// you), derived from the ONE debt engine: the viewer's edges of
    /// `openDebts(in:)`, summed per currency. Largest magnitude first.
    /// Empty = you're square in this group (others may still owe each
    /// other). Currencies are never summed together — the old cross-currency
    /// `groupNet` added ฿1,000 and $30 into one number and stamped it with
    /// the group's currency.
    public func groupNetsByCurrency(_ group: SplitGroup, currentUid: String) -> [(currency: String, net: Decimal)] {
        var byCurrency: [String: Decimal] = [:]
        for edge in viewerEdgeBalances(in: group, currentUid: currentUid) {
            byCurrency[edge.currency, default: 0] += edge.netBalance
        }
        return byCurrency
            .filter { Self.magnitude($0.value) >= Self.dust($0.key) }
            .map { (currency: $0.key, net: $0.value) }
            .sorted { Self.magnitude($0.net) > Self.magnitude($1.net) }
    }

    /// Per-member balances within a group, from your perspective — one row
    /// per (member, settlement currency), because expenses may be logged in
    /// currencies other than the group default and those must never sum.
    /// With "simplify debts" on, the pairwise web is restructured into the
    /// fewest transfers — and rows + settle targets both use that view, so
    /// what you see is exactly what a settle records against.
    public func groupBalances(_ group: SplitGroup, currentUid: String) -> [FriendBalance] {
        // ONE ENGINE, both semantics: the rows are the viewer's edges of
        // `openDebts(in:)` — the net graph when the group simplifies, the
        // pairwise web otherwise. For a pairwise group the edges equal the
        // old direct-calculator nets per (member, currency); deriving them
        // here means rows, settle targets, header, and settled badge can
        // never disagree. Currencies never mix without a live rate.
        viewerEdgeBalances(in: group, currentUid: currentUid)
            .sorted { abs(($0.netBalance as NSDecimalNumber).doubleValue) > abs(($1.netBalance as NSDecimalNumber).doubleValue) }
    }

    // MARK: - Member profiles & activity feed

    /// Cached public profiles (name + photo) keyed by uid.
    public private(set) var memberProfiles: [String: SplitMemberProfile] = [:]

    /// Loads profiles for a group's members (photos + fresh names).
    /// Best-effort: failures just leave monogram fallbacks.
    public func loadMemberProfiles(for group: SplitGroup) async {
        let missing = group.memberUids.filter { memberProfiles[$0] == nil }
        guard !missing.isEmpty,
              let profiles = try? await service.memberProfiles(uids: missing) else { return }
        for profile in profiles {
            memberProfiles[profile.uid] = profile
        }
    }

    public func photoURL(for uid: String) -> String? {
        memberProfiles[uid]?.photoURL
            ?? friends.first(where: { $0.friendUid == uid })?.photoURL
    }

    /// One chronological feed per group — expenses and payments interleaved,
    /// newest first, like a group conversation rather than two ledger tables.
    public enum GroupActivityItem: Identifiable, Equatable {
        case expense(SplitExpense)
        case payment(SplitSettlement)
        case change(SplitChangeEvent)

        public var id: String {
            switch self {
            case .expense(let e): return "expense-\(e.id)"
            case .payment(let s): return "payment-\(s.id)"
            case .change(let c): return "change-\(c.id)"
            }
        }

        public var date: Date {
            switch self {
            case .expense(let e): return e.createdAt
            case .payment(let s): return s.createdAt
            case .change(let c): return c.createdAt
            }
        }
    }

    /// Bumped on EVERY ledger mutation — bills, payments and amendment slips
    /// via `SplitLedger.revision`, plus group changes. Screens key cached
    /// derived snapshots off this instead of recomputing balances and
    /// statements during body evaluation.
    ///
    /// Combining the two counters by addition is safe for the only question
    /// ever asked of it ("is this the same value as last time?"): both sides
    /// are monotonic, so any mutation on either side changes the sum.
    public var ledgerRevision: Int { ledgerStore.revision &+ groupsRevision }

    /// Every derived truth the group screen renders, computed ONCE per
    /// ledger mutation instead of once per section per body pass.
    public struct GroupLedgerSnapshot {
        public let pulse: GroupPulse
        public let balances: [FriendBalance]
        public let activity: [GroupActivityItem]
        public let othersDebts: [OpenGroupDebt]
        public let isSettled: Bool
        public let statement: GroupStatement
        public let summary: GroupSummary
    }

    /// A cheap fingerprint of ONE group's ledger slice. If it hasn't moved,
    /// the open group's snapshot rebuild can bail even though the GLOBAL
    /// ledgerRevision advanced (a change in some OTHER group). Counts + ids +
    /// updatedAt-ish fields, no full recompute.
    public func groupLedgerFingerprint(for groupId: String) -> Int {
        var hasher = Hasher()
        for expense in expenses where expense.groupId == groupId {
            hasher.combine(expense.id)
            hasher.combine(expense.amount)
            hasher.combine(expense.splitAmounts.count)
        }
        for settlement in settlements where settlement.groupId == groupId {
            hasher.combine(settlement.id)
            hasher.combine(settlement.amount)
        }
        if let group = groups.first(where: { $0.id == groupId }) {
            hasher.combine(group.memberUids.count)
            hasher.combine(group.simplifyDebts ?? false)
            hasher.combine(group.plannedCosts?.count ?? 0)
            hasher.combine(group.budget)
        }
        hasher.combine(changeEvents.filter { $0.groupId == groupId }.count)
        return hasher.finalize()
    }

    public func groupLedgerSnapshot(
        for group: SplitGroup,
        currentUid: String,
        fallbackCurrency: String
    ) -> GroupLedgerSnapshot {
        let statementCurrency = (group.currency?.isEmpty == false) ? group.currency! : fallbackCurrency
        return GroupLedgerSnapshot(
            pulse: GroupPulseCalculator.pulse(
                group: group, expenses: expenses, fallbackCurrency: fallbackCurrency
            ),
            balances: groupBalances(group, currentUid: currentUid),
            activity: groupActivity(group),
            othersDebts: openDebts(in: group)
                .filter { $0.fromUid != currentUid && $0.toUid != currentUid },
            isSettled: isGroupSettled(group),
            statement: GroupSummaryCalculator.statement(
                group: group, expenses: expenses, fallbackCurrency: fallbackCurrency,
                // The unsettled line comes from the ONE debt engine — the
                // statement never re-derives who owes whom.
                unsettled: groupUnsettledTotal(group, in: statementCurrency)
            ),
            summary: GroupSummaryCalculator.summarize(
                group: group, expenses: expenses, fallbackCurrency: fallbackCurrency
            )
        )
    }

    public func groupActivity(_ group: SplitGroup) -> [GroupActivityItem] {
        let items = groupExpenses(group).map(GroupActivityItem.expense)
            + groupSettlements(group).map(GroupActivityItem.payment)
            + changeEvents.filter { $0.groupId == group.id }.map(GroupActivityItem.change)
        return items.sorted { $0.date > $1.date }
    }

    /// Everything that happened across ALL of Split — expenses and payments,
    /// group and non-group — as one stream for the main screen.
    @ObservationIgnored private var cachedActivityFeed: [GroupActivityItem] = []
    @ObservationIgnored private var cachedActivityFeedRevision = -1

    /// The whole-Split stream, memoized. Rebuilt only when the ledger
    /// actually changes — the screen calls this for preview, full feed, ids
    /// and animation seeding, which used to re-merge+re-sort every time.
    public func activityFeed() -> [GroupActivityItem] {
        if cachedActivityFeedRevision == ledgerRevision {
            return cachedActivityFeed
        }
        let items = expenses.map(GroupActivityItem.expense)
            + settlements.map(GroupActivityItem.payment)
        cachedActivityFeed = items.sorted { $0.date > $1.date }
        cachedActivityFeedRevision = ledgerRevision
        return cachedActivityFeed
    }

    /// Everything you and this friend have done together — shared expenses
    /// and payments between you, newest first. The friend page's history.
    public func friendActivity(_ friendUid: String) -> [GroupActivityItem] {
        let sharedExpenses = expenses
            .filter { $0.participants.contains(friendUid) }
            .map(GroupActivityItem.expense)
        let pairPayments = settlements
            .filter { $0.fromUid == friendUid || $0.toUid == friendUid }
            .map(GroupActivityItem.payment)
        return (sharedExpenses + pairPayments).sorted { $0.date > $1.date }
    }

    /// Most recent expense shared with this friend — relationship context
    /// for friend cards ("Last split: Chipotle · 2d ago").
    public func lastSharedExpense(with friendUid: String) -> SplitExpense? {
        expenses
            .filter { $0.participants.contains(friendUid) }
            .max(by: { $0.createdAt < $1.createdAt })
    }

    /// Group name for tagging feed rows ("· Goa Trip"); nil when non-group.
    public func groupName(for groupId: String?) -> String? {
        guard let groupId else { return nil }
        return groups.first(where: { $0.id == groupId })?.name
    }

    /// Ledger label for a doc. "Personal" is reserved for docs that truly
    /// have NO group; a doc whose groupId no longer resolves (the group was
    /// deleted, or this account left / was removed) says so honestly.
    /// Falling back to "Personal" for those misfiled group history into the
    /// friend ledger's story — a trip dinner labeled like a one-on-one IOU.
    public func ledgerDisplayName(for groupId: String?) -> String {
        guard let groupId, !groupId.isEmpty else { return "Personal" }
        return groupName(for: groupId) ?? "Deleted group"
    }

    /// Payments recorded inside this group, newest first — the group's
    /// history should show money moving, not just balances changing.
    public func groupSettlements(_ group: SplitGroup) -> [SplitSettlement] {
        settlements
            .filter { $0.groupId == group.id }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Pulls the group's COMPLETE ledger — every bill and payment, including
    /// ones between other members — and merges it into the one center.
    /// Called when a group detail opens; `load()` does the same for all
    /// groups, so this is freshness, not correctness.
    public func refreshGroupSettlements(userId: String, group: SplitGroup) async {
        var mergedExpenses = expenses
        var mergedSettlements = settlements
        if let full = try? await service.groupExpenses(groupId: group.id) {
            mergedExpenses.append(contentsOf: full.filter { !isRecentlyDeleted($0.id) })
        }
        if let full = try? await service.groupSettlements(groupId: group.id) {
            mergedSettlements.append(contentsOf: full.filter { !isRecentlyDeleted($0.id) })
        }
        ledgerStore.expenses = Self.dedupedById(mergedExpenses).sorted { $0.createdAt > $1.createdAt }
        ledgerStore.settlements = Self.dedupedById(mergedSettlements).sorted { $0.createdAt > $1.createdAt }
        recomputeBalances(currentUid: userId)
    }

    /// Keeps exactly one opened group live. The main Split tab remains
    /// pull-to-refresh; group detail gets the chat-like realtime behavior.
    private func startUserRealtime(userId: String) {
        guard userRealtimeUserId != userId || userRealtimeSubscription == nil else { return }
        userRealtimeSubscription?.cancel()
        userRealtimeSubscription = nil
        userRealtimeUserId = userId
        liveExpenseIds = []
        liveSettlementIds = []
        userRealtimeSubscription = service.observeUserSplitData(
            userId: userId,
            onUpdate: { [weak self] update in
                Task { @MainActor [weak self] in
                    self?.applyUserRealtime(update, userId: userId)
                }
            },
            onError: { _ in
                // Firestore streams re-establish themselves after network
                // blips, and the pull paths (tab appear, foreground,
                // pull-to-refresh) remain as backstops — a transient drop
                // earns no banner.
            }
        )
    }

    private func applyUserRealtime(_ update: SplitUserRealtimeUpdate, userId: String) {
        guard userRealtimeUserId == userId else { return }
        switch update {
        case .friends(let fresh):
            friends = fresh
        case .groups(let fresh):
            groups = fresh
        case .changeEvents(let fresh):
            ledgerStore.changeEvents = fresh
        case .expenses(let fresh):
            let result = Self.mergeLiveDelivery(
                fresh: fresh, existing: expenses, previouslyLiveIds: liveExpenseIds
            )
            ledgerStore.expenses = result.merged
            liveExpenseIds = result.liveIds
        case .settlements(let fresh):
            let result = Self.mergeLiveDelivery(
                fresh: fresh, existing: settlements, previouslyLiveIds: liveSettlementIds
            )
            ledgerStore.settlements = result.merged
            liveSettlementIds = result.liveIds
        }
        recomputeBalances(currentUid: userId)
    }

    /// THE LIVE-MERGE CONTRACT, pure and testable. A live query re-delivers
    /// the COMPLETE current answer for its slice, but the app's arrays also
    /// hold docs from other sources (whole-room group pulls, offline-parked
    /// writes, optimistic inserts still confirming). Merging them safely is
    /// exactly the code most likely to break silently, so it lives here as a
    /// pure function the tests pin:
    ///   • fresh WINS for every id it carries (edits land),
    ///   • an id the query USED to deliver but no longer does was deleted or
    ///     de-scoped → it must vanish,
    ///   • an id from another source (never in the live set) SURVIVES,
    ///   • result is de-duped and newest-first.
    ///
    /// The rule itself now lives on `SplitLedger`, where it can be tested
    /// without a view model. This stays as the entry point the existing
    /// tests and call sites use.
    static func mergeLiveDelivery<T: Identifiable & SplitTimestamped>(
        fresh: [T],
        existing: [T],
        previouslyLiveIds: Set<T.ID>
    ) -> (merged: [T], liveIds: Set<T.ID>) {
        let result = SplitLedger.mergeLiveDelivery(
            fresh: fresh, existing: existing, previouslyLiveIds: previouslyLiveIds
        )
        return (result.merged, result.liveIds)
    }

    public func startObservingGroup(userId: String, group: SplitGroup) {
        guard !userId.isEmpty else { return }
        guard liveGroupId != group.id else { return }

        stopObservingGroup()
        liveGroupId = group.id
        groupLiveError = nil
        liveReconnectAttempts = 0

        guard let subscription = service.observeGroupActivity(
            userId: userId,
            groupId: group.id,
            onUpdate: { [weak self] snapshot in
                Task { [weak self] in
                    await MainActor.run {
                        self?.applyGroupRealtimeSnapshot(snapshot, groupId: group.id, userId: userId)
                    }
                }
            },
            onError: { [weak self] message in
                Task { [weak self] in
                    await self?.handleLiveGroupError(message, userId: userId, group: group)
                }
            }
        ) else {
            liveGroupId = nil
            return
        }

        groupRealtimeSubscription = subscription
    }

    /// A dropped live listener heals itself: no "updates paused" banner. We
    /// quietly pull the freshest ledger so nothing looks stale, then try to
    /// re-establish the stream after a short backoff. Only after several
    /// failures in a row do we keep the last data on screen — still silent,
    /// since the scene-foreground path re-subscribes anyway.
    private func handleLiveGroupError(_ message: String, userId: String, group: SplitGroup) async {
        guard liveGroupId == group.id else { return }
        groupLiveError = message                 // internal diagnostics only
        // Refresh once so the screen stays current even while the stream is down.
        await refreshGroupSettlements(userId: userId, group: group)

        guard liveReconnectAttempts < 4 else { return }
        liveReconnectAttempts += 1
        let delay = UInt64(min(8, 1 << liveReconnectAttempts)) * 1_000_000_000
        try? await Task.sleep(nanoseconds: delay)
        // Still on this group and still without a live stream? Re-subscribe.
        guard liveGroupId == group.id else { return }
        let attempts = liveReconnectAttempts
        // The dead stream must be torn down FIRST: startObservingGroup's
        // "already live" guard keys on liveGroupId, which was still set —
        // so every reconnect attempt returned at the door and one network
        // blip silently downgraded the screen to pull-to-refresh forever.
        stopObservingGroup(groupId: group.id)
        startObservingGroup(userId: userId, group: group)
        liveReconnectAttempts = attempts         // preserve the backoff ladder
    }

    public func stopObservingGroup(groupId: String? = nil) {
        guard groupId == nil || liveGroupId == groupId else { return }
        groupRealtimeSubscription?.cancel()
        groupRealtimeSubscription = nil
        liveGroupId = nil
        groupLiveError = nil
    }

    /// Ids deleted locally moments ago. A racing snapshot may still carry
    /// the doc — filtering inside a short window stops a deleted payment
    /// flashing back before the server delete propagates.
    private var recentlyDeletedIds: [String: Date] = [:]

    private func markDeleted(_ id: String) {
        recentlyDeletedIds[id] = Date()
        let pruneCutoff = Date().addingTimeInterval(-300)
        recentlyDeletedIds = recentlyDeletedIds.filter { $0.value > pruneCutoff }
    }

    private func isRecentlyDeleted(_ id: String) -> Bool {
        guard let at = recentlyDeletedIds[id] else { return false }
        return at > Date().addingTimeInterval(-120)
    }

    private func applyGroupRealtimeSnapshot(
        _ snapshot: SplitGroupRealtimeSnapshot,
        groupId: String,
        userId: String
    ) {
        guard liveGroupId == groupId else { return }

        // A delivered snapshot means the live stream is healthy again.
        liveReconnectAttempts = 0
        groupLiveError = nil

        // ECHO GUARD: Firestore listeners frequently re-deliver identical
        // snapshots (metadata-only changes, reconnects). If nothing in this
        // group actually changed, skip the whole remove/append/sort/
        // recompute chain — one cheap comparison instead.
        if let liveGroupDoc = snapshot.group,
           groups.first(where: { $0.id == liveGroupDoc.id }) == liveGroupDoc,
           expenses.filter({ $0.groupId == groupId }) == snapshot.expenses,
           settlements.filter({ $0.groupId == groupId }) == snapshot.settlements {
            return
        }

        if let group = snapshot.group {
            if let index = groups.firstIndex(where: { $0.id == group.id }) {
                groups[index] = group
            } else {
                groups.insert(group, at: 0)
            }
            Task { await loadMemberProfiles(for: group) }
        } else {
            groups.removeAll { $0.id == groupId }
        }

        // MERGE, never clobber: the snapshot is truth for this group, but a
        // write recorded seconds ago may not be in it yet (listener races,
        // pending server timestamps). Local items missing from the snapshot
        // survive inside a short grace window instead of "un-settling" the
        // user's payment before their eyes. Ids stay unique by construction.
        let graceCutoff = Date().addingTimeInterval(-120)

        let snapshotExpenseIds = Set(snapshot.expenses.map(\.id))
        let retainedExpenses = expenses.filter {
            $0.groupId == groupId && !snapshotExpenseIds.contains($0.id)
                && ($0.createdAt > graceCutoff || pendingSyncIds.contains($0.id))
        }
        let snapshotSettlementIds = Set(snapshot.settlements.map(\.id))
        let retainedSettlements = settlements.filter {
            $0.groupId == groupId && !snapshotSettlementIds.contains($0.id)
                && ($0.createdAt > graceCutoff || pendingSyncIds.contains($0.id))
        }

        // One scoped swap for both collections: the snapshot is truth for
        // this group, retained records ride along, every other group and
        // ad-hoc record is untouched, and the result is deduped newest-first.
        ledgerStore.replaceGroup(
            groupId,
            expenses: snapshot.expenses.filter { !isRecentlyDeleted($0.id) },
            settlements: snapshot.settlements.filter { !isRecentlyDeleted($0.id) },
            retainedExpenses: retainedExpenses,
            retainedSettlements: retainedSettlements
        )

        // A live snapshot arriving means we're connected — good moment to
        // land anything parked offline (throttled inside).
        if !pendingSyncIds.isEmpty {
            Task { await flushPendingWrites(userId: userId) }
        }

        groupLiveError = nil
        recomputeBalances(currentUid: userId)
    }

    public func groupExpenses(_ group: SplitGroup) -> [SplitExpense] {
        expenses.filter { $0.groupId == group.id }
    }

    /// Suggested transfers that settle the group, filtered to ones involving you.
    public func groupSuggestedSettlements(_ group: SplitGroup, currentUid: String) -> [SuggestedTransfer] {
        // Pairwise within the group's ledger — settle with exactly who you
        // owe in this group (see suggestedSettlements for why).
        let balances = groupBalances(group, currentUid: currentUid)
        return Self.pairwiseTransfers(balances: balances, currentUid: currentUid)
    }

    /// The viewer's edges of the group's debt view, as balances — the ONE
    /// debt engine (`openDebts`) already branches on the group's semantics
    /// and nets per currency by construction. (The old local netting here
    /// was currency-blind, so €10 owed and $10 owing numerically cancelled:
    /// the debt row vanished while the group correctly reported "unsettled".)
    private func viewerEdgeBalances(in group: SplitGroup, currentUid: String) -> [FriendBalance] {
        openDebts(in: group).compactMap { debt -> FriendBalance? in
            if debt.toUid == currentUid {
                return FriendBalance(
                    friendUid: debt.fromUid,
                    displayName: displayName(for: debt.fromUid, currentUserId: currentUid),
                    netBalance: debt.amount,
                    currency: debt.currency
                )
            }
            if debt.fromUid == currentUid {
                return FriendBalance(
                    friendUid: debt.toUid,
                    displayName: displayName(for: debt.toUid, currentUserId: currentUid),
                    netBalance: -debt.amount,
                    currency: debt.currency
                )
            }
            return nil
        }
    }

    @discardableResult
    public func createGroup(
        userId: String,
        name: String,
        memberUids: [String],
        currency: String? = nil,
        kind: SplitGroupKind? = nil
    ) async -> Bool {
        let cleanName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !cleanName.isEmpty else {
            errorMessage = "Give the group a name."
            return false
        }
        guard !memberUids.isEmpty else {
            errorMessage = "Pick at least one friend."
            return false
        }
        // Consent gate: only mutual friends can be pulled into a group.
        let acceptedIds = Set(acceptedFriends.map(\.friendUid))
        guard memberUids.allSatisfy({ acceptedIds.contains($0) }) else {
            errorMessage = "You can only add friends who accepted your request."
            return false
        }

        let allMemberUids = Self.uniqueMemberUids([userId] + memberUids)
        let names = await memberNameMap(for: allMemberUids)

        let group = SplitGroup(
            id: makeId(),
            name: cleanName,
            memberUids: allMemberUids,
            memberNames: names,
            createdBy: userId,
            currency: currency,
            kindRawValue: kind?.rawValue
        )
        do {
            try await service.createGroup(group)
            groups.insert(group, at: 0)
            errorMessage = nil
            AnalyticsTracker.shared.track(.splitGroupCreated(
                kind: group.kind.rawValue,
                memberCount: allMemberUids.count
            ))
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    private func memberNameMap(for uids: [String]) async -> [String: String] {
        var names: [String: String] = [:]
        if let profiles = try? await service.memberProfiles(uids: uids) {
            for profile in profiles {
                memberProfiles[profile.uid] = profile
                let clean = profile.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    names[profile.uid] = clean
                }
            }
        }

        for uid in uids where names[uid] == nil {
            let fallback = displayName(for: uid).trimmingCharacters(in: .whitespacesAndNewlines)
            names[uid] = fallback.caseInsensitiveCompare("you") == .orderedSame || fallback.isEmpty
                ? "Friend"
                : fallback
        }
        return names
    }

    private static func uniqueMemberUids(_ uids: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for uid in uids {
            guard !uid.isEmpty, !seen.contains(uid) else { continue }
            seen.insert(uid)
            result.append(uid)
        }
        return result
    }

    // MARK: - Group roster & settings (restored)
    public func deleteGroup(userId: String, groupId: String) async -> Bool {
        // Deleting a group deletes its ledger. Refuse while any balance is
        // open — the money conversation has to finish first.
        if let group = groups.first(where: { $0.id == groupId }), !isGroupSettled(group) {
            errorMessage = "Balances are still open in \(group.name) — settle up before deleting the group."
            return false
        }
        do {
            try await service.deleteGroup(id: groupId)
            groups.removeAll { $0.id == groupId }
            // Deleting a group deletes its ledger — locally too, and the
            // balances must recompute from what remains. This matters MOST
            // for a simplified group: with the group doc gone, its
            // net-zero-but-pairwise-open docs would otherwise be re-read as
            // pairwise debts, resurrecting balances the group itself called
            // settled (the Thailand ring, again).
            ledgerStore.removeGroup(groupId)
            recomputeBalances(currentUid: userId)
            stopObservingGroup(groupId: groupId)
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    // MARK: - Group roster & settings

    @discardableResult
    public func renameGroup(groupId: String, name: String) async -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            errorMessage = "Give the group a name."
            return false
        }
        guard var group = groups.first(where: { $0.id == groupId }) else {
            errorMessage = "We could not find that group — pull to refresh."
            return false
        }
        group.name = clean
        return await applyGroupUpdate(group)
    }

    /// Adds accepted friends who aren't already in the group.
    @discardableResult
    public func addMembers(groupId: String, memberUids newUids: [String]) async -> Bool {
        guard var group = groups.first(where: { $0.id == groupId }) else {
            errorMessage = "We could not find that group — pull to refresh."
            return false
        }
        let acceptedIds = Set(acceptedFriends.map(\.friendUid))
        let toAdd = newUids.filter { !group.memberUids.contains($0) && acceptedIds.contains($0) }
        guard !toAdd.isEmpty else {
            errorMessage = "Pick friends who've accepted your request."
            return false
        }
        group.memberUids.append(contentsOf: toAdd)
        for uid in toAdd { group.memberNames[uid] = displayName(for: uid) }
        return await applyGroupUpdate(group)
    }

    /// Removes a member — blocked while they still have an open balance, so a
    /// debt can never be silently dropped by removing someone.
    @discardableResult
    public func removeMember(groupId: String, memberUid: String) async -> Bool {
        guard var group = groups.first(where: { $0.id == groupId }) else {
            errorMessage = "We could not find that group — pull to refresh."
            return false
        }
        guard memberUid != group.createdBy else {
            errorMessage = "The group's creator can't be removed."
            return false
        }
        if memberHasOpenBalanceInGroup(memberUid, group: group) {
            errorMessage = "\(displayName(for: memberUid)) still has an open balance here — settle up before removing them."
            return false
        }
        group.memberUids.removeAll { $0 == memberUid }
        group.memberNames.removeValue(forKey: memberUid)
        return await applyGroupUpdate(group)
    }

    /// Reclassifies a group ("this crew is actually a trip") — the Pulse
    /// re-tailors itself immediately.
    @discardableResult
    public func setGroupKind(groupId: String, kind: SplitGroupKind) async -> Bool {
        guard var group = groups.first(where: { $0.id == groupId }) else { return false }
        group.kind = kind
        return await applyGroupUpdate(group)
    }

    @discardableResult
    public func setGroupEmoji(groupId: String, emoji: String?) async -> Bool {
        guard var group = groups.first(where: { $0.id == groupId }) else { return false }
        let trimmed = emoji?.trimmingCharacters(in: .whitespacesAndNewlines)
        group.coverEmoji = (trimmed?.isEmpty == false) ? trimmed : nil
        // A chosen emoji replaces any prior photo so the icon is unambiguous.
        if group.coverEmoji != nil { group.coverPhotoURL = nil }
        return await applyGroupUpdate(group)
    }

    /// Sets (or clears) the group's uploaded cover photo. A photo takes priority
    /// over emoji as the icon.
    @discardableResult
    public func setGroupPhotoURL(groupId: String, url: String?) async -> Bool {
        guard var group = groups.first(where: { $0.id == groupId }) else { return false }
        let trimmed = url?.trimmingCharacters(in: .whitespacesAndNewlines)
        group.coverPhotoURL = (trimmed?.isEmpty == false) ? trimmed : nil
        if group.coverPhotoURL != nil { group.coverEmoji = nil }
        return await applyGroupUpdate(group)
    }

    @discardableResult
    public func setGroupBudget(groupId: String, budget: Decimal?) async -> Bool {
        guard var group = groups.first(where: { $0.id == groupId }) else { return false }
        group.budget = (budget ?? 0) > 0 ? budget : nil
        return await applyGroupUpdate(group)
    }

    /// Pulls live member profiles and rewrites the group's denormalized names
    /// so a member who renamed themselves no longer shows a stale label.
    @discardableResult
    public func refreshGroupMemberNames(groupId: String) async -> Bool {
        guard let existing = groups.first(where: { $0.id == groupId }) else { return false }
        await loadMemberProfiles(for: existing)
        guard var group = groups.first(where: { $0.id == groupId }) else { return false }
        var changed = false
        for uid in group.memberUids {
            if let live = memberProfiles[uid]?.displayName,
               !live.isEmpty,
               live != group.memberNames[uid] {
                group.memberNames[uid] = live
                changed = true
            }
        }
        guard changed else { return true }
        return await applyGroupUpdate(group)
    }

    /// One open pairwise debt inside a group — who owes whom, in what
    /// currency. The group-wide truth (not just the viewer's slice).
    public struct OpenGroupDebt: Identifiable, Equatable, Sendable {
        public let fromUid: String   // debtor
        public let toUid: String     // creditor
        public let amount: Decimal
        public let currency: String
        public var id: String { "\(fromUid)|\(toUid)|\(currency)" }
    }

    /// One pass over the group's docs building every pairwise net at once —
    /// the members × ledger walk collapsed to ledger-size work.
    /// Key semantics: (a, b, currency) with a < b; positive net = b owes a.
    private struct PairKey: Hashable {
        let a: String
        let b: String
        let currency: String
    }

    private func pairwiseLedger(for group: SplitGroup) -> [PairKey: Decimal] {
        var nets: [PairKey: Decimal] = [:]

        func add(owedBy debtor: String, to creditor: String, _ amount: Decimal, _ currency: String) {
            guard debtor != creditor, amount != 0 else { return }
            if creditor < debtor {
                nets[PairKey(a: creditor, b: debtor, currency: currency), default: 0] += amount
            } else {
                nets[PairKey(a: debtor, b: creditor, currency: currency), default: 0] -= amount
            }
        }

        for expense in expenses where expense.groupId == group.id {
            let currency = expense.resolvedSettlementCurrency
            let rate = expense.resolvedRate
            for participant in expense.participants where participant != expense.paidBy {
                let share = max(expense.splitAmounts[participant] ?? 0, 0) * rate
                add(owedBy: participant, to: expense.paidBy, share, currency)
            }
        }
        for settlement in settlements where settlement.groupId == group.id {
            // A payment from → to means `to` now "owes" `from` that much —
            // identical to SplitBalanceCalculator's settlement handling.
            add(
                owedBy: settlement.toUid,
                to: settlement.fromUid,
                max(settlement.amount, 0) * settlement.resolvedRate,
                settlement.resolvedSettlementCurrency
            )
        }
        return nets
    }

    /// Who still owes whom. MUST branch the same way `isGroupSettled` does,
    /// or the screen contradicts itself.
    ///
    /// The Thailand import made the cost of getting this wrong concrete: four
    /// people, every net exactly zero, and yet six pairwise rows totalling
    /// $1,658.52 sat under a header that said "All settled". Each row was
    /// real history — but they formed a closed ring (A→B→C→A), so nobody
    /// actually had to send anyone anything. A simplified group is asking
    /// "who must still move money", and the honest answer there is nobody.
    /// True when a group doc references anyone no longer on the roster —
    /// the precondition for every "history is frozen" guard. Non-group
    /// docs (ad-hoc friend splits) never qualify.
    private func involvesFormerMember(uids: [String], groupId: String?) -> Bool {
        guard let groupId, let group = groups.first(where: { $0.id == groupId }) else { return false }
        let members = Set(group.memberUids)
        return uids.contains { !members.contains($0) }
    }

    /// Everyone with a seat at the debt table: the roster PLUS anyone the
    /// ledger still references. People can only leave settled and their
    /// history is frozen afterward, so this is pure defense-in-depth — it
    /// catches legacy data and anything a non-conforming client writes,
    /// and guarantees the debt list can never show an accusation with no
    /// accused.
    private func ledgerParticipants(of group: SplitGroup, in ledger: [PairKey: Decimal]) -> [String] {
        var uids = Set(group.memberUids)
        for (key, net) in ledger where Self.magnitude(net) >= Self.dust(key.currency) {
            uids.insert(key.a)
            uids.insert(key.b)
        }
        return Array(uids)
    }

    public func openDebts(in group: SplitGroup) -> [OpenGroupDebt] {
        let ledger = pairwiseLedger(for: group)
        let debts: [OpenGroupDebt]
        if group.simplifyDebts == true {
            debts = simplifiedDebts(from: ledger, members: ledgerParticipants(of: group, in: ledger))
        } else {
            let members = Set(group.memberUids)
            var pairwise: [OpenGroupDebt] = []
            for (key, net) in ledger {
                guard members.contains(key.a) || members.contains(key.b) else { continue }
                guard Self.magnitude(net) >= Self.dust(key.currency) else { continue }
                pairwise.append(OpenGroupDebt(
                    fromUid: net > 0 ? key.b : key.a,
                    toUid: net > 0 ? key.a : key.b,
                    amount: net < 0 ? -net : net,
                    currency: key.currency
                ))
            }
            debts = pairwise
        }
        return debts.sorted {
            (($0.amount as NSDecimalNumber).doubleValue) > (($1.amount as NSDecimalNumber).doubleValue)
        }
    }

    /// One member's net position while the simplifier is working.
    private struct NetPosition {
        let uid: String
        var net: Decimal
    }

    private static func magnitude(_ value: Decimal) -> Double {
        abs(NSDecimalNumber(decimal: value).doubleValue)
    }

    /// THE DUST FLOOR, and it belongs to the CURRENCY — one smallest payable
    /// unit, never a hardcoded 0.01.
    ///
    /// This engine and `SettlementSuggestionCalculator` have to agree about
    /// what counts as an open position, because `isGroupSettled` reads the
    /// engine's answer while `openDebts` routes simplified groups through the
    /// matcher. They did not agree: everything here compared against 0.01
    /// while the matcher had already moved to `SupportedCurrencies
    /// .smallestUnit(for:)`. In yen that split the two apart — a trip paid
    /// off to the last payable yen left ¥0.15 of FX dust, which the matcher
    /// (floor ¥1) dropped and this engine (floor 0.01) kept. The debt list
    /// went empty, `isGroupSettled` stayed false, and Close Trip, delete-group
    /// and remove-member all refused forever over a debt no payment could
    /// clear. Three-decimal currencies broke the other way: 0.01 is TEN fils,
    /// so real KWD debts were erased from the ledger.
    ///
    /// Every dust test in this file goes through here. If you are comparing
    /// money against a literal, you are reintroducing that bug.
    private static func dust(_ currency: String) -> Double {
        (SupportedCurrencies.smallestUnit(for: currency) as NSDecimalNumber).doubleValue
    }

    /// One member's net in ONE currency. Was a `"uid|currency"` string that
    /// every caller had to split apart again — and callers that only wanted
    /// the number silently lost the currency, which is how they ended up
    /// comparing against a hardcoded floor.
    private struct MemberCurrencyKey: Hashable {
        let uid: String
        let currency: String
    }

    /// Deterministic order: biggest amount first, uid breaks ties — the
    /// same ledger always renders the same rows.
    /// Collapses each member's NET position into the fewest transfers that
    /// clear the group. Debts that cancel in a ring vanish, because they
    /// cost nobody anything; the matching itself lives in
    /// `SettlementSuggestionCalculator.suggestTransfers` (see its notes).
    private func simplifiedDebts(
        from ledger: [PairKey: Decimal],
        members: [String]
    ) -> [OpenGroupDebt] {
        // Currencies never net against each other — no invented FX.
        var byCurrency: [String: [NetPosition]] = [:]
        for (key, net) in memberNets(from: ledger, members: members) {
            byCurrency[key.currency, default: []].append(NetPosition(uid: key.uid, net: net))
        }

        // ONE MATCHER for the whole app: the consolidation-first algorithm
        // in SettlementSuggestionCalculator (exact twins, then smallest
        // position cleared in full against the largest opposite). The old
        // inline greedy here paired largest-with-largest, which split small
        // positions across two counterparties for no benefit — and meant a
        // Splitwise import of the same trip showed a different (but equally
        // valid) payment plan than Splitwise itself.
        var debts: [OpenGroupDebt] = []
        for (currency, entries) in byCurrency {
            var nets: [String: Decimal] = [:]
            for entry in entries where Self.magnitude(entry.net) >= Self.dust(currency) {
                nets[entry.uid] = entry.net
            }
            guard !nets.isEmpty else { continue }
            for transfer in SettlementSuggestionCalculator.suggestTransfers(
                netPositions: nets, currency: currency
            ) where Self.magnitude(transfer.amount) >= Self.dust(currency) {
                debts.append(OpenGroupDebt(
                    fromUid: transfer.fromUid,
                    toUid: transfer.toUid,
                    amount: transfer.amount,
                    currency: currency
                ))
            }
        }
        return debts
    }

    /// True when nobody in the group owes anybody — every member's net is
    /// zero in every currency. The only state in which the group may be
    /// deleted (or a member removed): open debts can never be silently
    /// destroyed with the group.
    public func isGroupSettled(_ group: SplitGroup) -> Bool {
        // Same branch as the balances display, now derived from ONE pairwise
        // pass. Simplified groups settle by per-PERSON nets; pairwise
        // otherwise. (See the Thailand bug: judging simplified groups by
        // pairwise showed "All square" yet refused the delete.)
        let ledger = pairwiseLedger(for: group)
        if group.simplifyDebts == true {
            // Same seat-at-the-table rule as openDebts: net over the roster
            // PLUS anyone the ledger references, so the header and the debt
            // list can never disagree about a person who left.
            return memberNets(from: ledger, members: ledgerParticipants(of: group, in: ledger))
                .allSatisfy { !Self.isOpen($0) }
        }
        let members = Set(group.memberUids)
        return ledger.allSatisfy { key, net in
            !(members.contains(key.a) || members.contains(key.b))
                || Self.magnitude(net) < Self.dust(key.currency)
        }
    }

    /// The statement's "Unsettled" line: what must still move between
    /// members RIGHT NOW in `currency`, from the ONE debt engine — the sum
    /// of open debts in that currency under the group's own semantics.
    /// (The old per-member calculator loop judged every group pairwise and
    /// silently dropped foreign-currency buckets.)
    public func groupUnsettledTotal(_ group: SplitGroup, in currency: String) -> Decimal {
        openDebts(in: group)
            .filter { $0.currency == currency }
            .reduce(Decimal(0)) { $0 + $1.amount }
    }

    public func memberHasOpenBalanceInGroup(_ memberUid: String, group: SplitGroup) -> Bool {
        let ledger = pairwiseLedger(for: group)
        if group.simplifyDebts == true {
            let nets = memberNets(from: ledger, members: [memberUid])
            return nets.contains { Self.isOpen($0) }
        }
        return ledger.contains { key, net in
            (key.a == memberUid || key.b == memberUid)
                && Self.magnitude(net) >= Self.dust(key.currency)
        }
    }

    /// Per-(member, currency) NET positions from the pairwise map.
    private func memberNets(
        from ledger: [PairKey: Decimal],
        members: [String]
    ) -> [MemberCurrencyKey: Decimal] {
        let wanted = Set(members)
        var nets: [MemberCurrencyKey: Decimal] = [:]
        for (key, net) in ledger {
            if wanted.contains(key.a) {
                nets[MemberCurrencyKey(uid: key.a, currency: key.currency), default: 0] += net
            }
            if wanted.contains(key.b) {
                nets[MemberCurrencyKey(uid: key.b, currency: key.currency), default: 0] -= net
            }
        }
        return nets
    }

    /// True when a per-(member, currency) net is real money — at least one
    /// payable unit of ITS OWN currency.
    private static func isOpen(_ entry: (key: MemberCurrencyKey, value: Decimal)) -> Bool {
        magnitude(entry.value) >= dust(entry.key.currency)
    }

    public func isGroupMuted(_ groupId: String) -> Bool {
        mutedGroupIds.contains(groupId)
    }

    /// Optimistic mute toggle — the bell flips instantly; failure flips it
    /// back with words.
    public func setGroupMuted(userId: String, groupId: String, muted: Bool) async {
        let previous = mutedGroupIds
        if muted { mutedGroupIds.insert(groupId) } else { mutedGroupIds.remove(groupId) }
        do {
            try await SyncStatusCenter.shared.track {
                try await service.setGroupMuted(userId: userId, groupId: groupId, muted: muted)
            }
        } catch {
            mutedGroupIds = previous
            errorMessage = "Couldn't update notifications for this group."
        }
    }

    @discardableResult
    public func setSimplifyDebts(groupId: String, enabled: Bool) async -> Bool {
        guard var group = groups.first(where: { $0.id == groupId }) else { return false }
        group.simplifyDebts = enabled
        let updated = await applyGroupUpdate(group)
        // SEMANTICS FLIP: a simplified group publishes person-level NET
        // transfers into the friend ledger; a pairwise group publishes raw
        // pair balances. The toggle changes which one — so every balance on
        // every surface must recompute NOW, not at the next unrelated
        // mutation. (applyGroupUpdate only swaps the group doc.)
        if updated, let uid = lastLoadedUserId {
            recomputeBalances(currentUid: uid)
        }
        return updated
    }

    /// THE CHECK, run against the group's own history: if every member's
    /// NET is zero while pairwise rows are still open, this group has been
    /// settling net-wise — cross-pair payments (pay C to clear a debt to B)
    /// are the fingerprint of Splitwise-style simplification, and they are
    /// the only way this state can arise from settle-ups. Adopt the setting
    /// automatically so "square in practice" reads as square on screen,
    /// instead of waiting for someone to discover a toggle.
    ///
    /// Heals groups imported before imports became net-semantic. Deliberately
    /// one-way and narrow: it only ever flips the setting ON, only when the
    /// net answer is "nobody owes anything" (so no real debt can be hidden),
    /// and only for the group's creator (rules gate group writes).
    /// Server persists attempted at most once per group per session — a
    /// failed background write must not retry itself into a nag.
    @ObservationIgnored private var netSettlementHealAttempts: Set<String> = []
    /// Double-tap guard for expense creation (content-keyed, in-flight only).
    @ObservationIgnored private var inFlightExpenseSubmissions: Set<String> = []

    @discardableResult
    public func adoptNetSettlementIfSquare(userId: String, groupId: String) async -> Bool {
        guard let index = groups.firstIndex(where: { $0.id == groupId }) else { return false }
        var group = groups[index]
        guard group.simplifyDebts != true else { return false }

        let ledger = pairwiseLedger(for: group)
        let members = Set(group.memberUids)
        let pairwiseOpen = ledger.contains { key, net in
            (members.contains(key.a) || members.contains(key.b))
                && Self.magnitude(net) >= Self.dust(key.currency)
        }
        guard pairwiseOpen else { return false }

        let netsSquare = memberNets(from: ledger, members: group.memberUids)
            .allSatisfy { !Self.isOpen($0) }
        guard netsSquare else { return false }

        // Only on REAL evidence: at least one recorded payment. A ring of
        // pure bills (round-robin coffees) can net to zero with nobody ever
        // settling — that's coincidence, not net-wise settling, and it must
        // not rewrite the group's semantics.
        guard settlements.contains(where: { $0.groupId == group.id }) else { return false }

        // Adopt LOCALLY first, for every member: the fingerprint is in the
        // ledger itself, so any device that can see the group can conclude
        // "settled" — the screen must be right regardless of write rights
        // or network. Then refresh every surface computed from it.
        group.simplifyDebts = true
        groups[index] = group
        recomputeBalances(currentUid: userId)

        // Persist QUIETLY, creator only (rules gate group writes), at most
        // once per session. This is a background nicety — its failure must
        // never surface as a banner over unrelated work. (The regression
        // this comment guards against: applyGroupUpdate sets errorMessage,
        // and the heal's permission failure nagged users mid-composer.)
        if group.createdBy == userId, !netSettlementHealAttempts.contains(groupId) {
            netSettlementHealAttempts.insert(groupId)
            do {
                try await service.updateGroup(group, rosterChanged: false)
            } catch {
                // Local adoption stands; the server catches up next session.
            }
        }
        return true
    }

    // MARK: - Splitwise import

    /// Executes an import plan: creates the group and writes its history,
    /// then lands everything locally in one move.
    @discardableResult
    public func importSplitwise(plan: SplitwiseImporter.Plan, userId: String) async -> Bool {
        var group = SplitGroup(
            id: plan.expenses.first?.groupId ?? plan.settlements.first?.groupId ?? makeId(),
            name: plan.groupName,
            memberUids: SplitViewModel.uniqueMemberUids([userId] + plan.memberUids),
            memberNames: plan.memberNames,
            createdBy: userId,
            createdAt: plan.earliestDate ?? Date(),
            currency: plan.currency
        )
        // ALWAYS net-semantic, and not a guess. The export carries no
        // simplify-debts flag to read, but it doesn't need one: Splitwise's
        // closing "Total balance" row states per-person NETS — that is the
        // semantics the file itself asserts — and settle-ups recorded under
        // simplification cross pairs (A pays C to clear a debt to B), which
        // only reconciles at the person level. Importing into a pairwise
        // group would land a fully-settled trip as a ring of open debts
        // that the user has to toggle away. Settled in Splitwise must mean
        // settled here, with no settings visit.
        group.simplifyDebts = true
        // The trip already knows when it happened — first bill to last
        // entry. Arriving with dates set lights up the group's operating
        // picture (statement header, Close Trip) without any setup.
        group.startDate = plan.earliestDate
        group.endDate = plan.latestDate
        do {
            try await SyncStatusCenter.shared.track {
                try await service.importSplitHistory(
                    group: group,
                    expenses: plan.expenses,
                    settlements: plan.settlements
                )
            }
            groups.insert(group, at: 0)
            let existingExpenseIds = Set(expenses.map(\.id))
            ledgerStore.expenses.append(contentsOf: plan.expenses.filter { !existingExpenseIds.contains($0.id) })
            ledgerStore.expenses.sort { $0.createdAt > $1.createdAt }
            let existingSettlementIds = Set(settlements.map(\.id))
            ledgerStore.settlements.append(contentsOf: plan.settlements.filter { !existingSettlementIds.contains($0.id) })
            ledgerStore.settlements.sort { $0.createdAt > $1.createdAt }
            recomputeBalances(currentUid: userId)
            errorMessage = nil
            AnalyticsTracker.shared.track(.splitwiseImported(
                bills: plan.expenses.count, payments: plan.settlements.count
            ))
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    // MARK: - Group operating picture (planned costs + dates)

    @discardableResult
    public func updateTripDates(groupId: String, start: Date?, end: Date?) async -> Bool {
        guard var group = groups.first(where: { $0.id == groupId }) else { return false }
        group.startDate = start
        group.endDate = end
        return await applyGroupUpdate(group)
    }

    @discardableResult
    public func addPlannedCost(
        userId: String,
        groupId: String,
        name: String,
        amount: Decimal,
        dueDate: Date? = nil
    ) async -> Bool {
        let cleanName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !cleanName.isEmpty else {
            errorMessage = "Name the planned cost."
            return false
        }
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return false
        }
        guard var group = groups.first(where: { $0.id == groupId }) else { return false }
        var costs = group.plannedCosts ?? []
        costs.append(GroupPlannedCost(name: cleanName, amount: amount, dueDate: dueDate, addedBy: userId))
        group.plannedCosts = costs
        return await applyGroupUpdate(group)
    }

    @discardableResult
    public func removePlannedCost(groupId: String, costId: String) async -> Bool {
        guard var group = groups.first(where: { $0.id == groupId }) else { return false }
        var costs = group.plannedCosts ?? []
        costs.removeAll { $0.id == costId }
        group.plannedCosts = costs
        return await applyGroupUpdate(group)
    }

    @discardableResult
    private func applyGroupUpdate(_ updated: SplitGroup) async -> Bool {
        // LEAN WRITE: only a roster change needs the expensive path (refetch
        // member profiles, rewrite the memberNames map, sync friend edges).
        // Preference/presentation edits (rename, budget, mute, dates, simplify,
        // planned costs) leave the roster alone → skip all of that and write
        // just the changed fields. Derived here so no caller can forget.
        let previousRoster = groups.first(where: { $0.id == updated.id })?.memberUids
        let rosterChanged = previousRoster.map { Set($0) != Set(updated.memberUids) } ?? true
        do {
            try await service.updateGroup(updated, rosterChanged: rosterChanged)
            if let index = groups.firstIndex(where: { $0.id == updated.id }) {
                groups[index] = updated
            }
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    // MARK: - Friends

    /// Mutual friends — the only people who can join groups and expenses.
    public var acceptedFriends: [SplitFriend] {
        friends.filter { $0.status == .accepted }
    }

    /// Requests waiting on YOUR answer.
    public var incomingRequests: [SplitFriend] {
        friends.filter { $0.status == .incoming }
    }

    /// Requests you sent that the other person hasn't answered yet.
    public var outgoingRequests: [SplitFriend] {
        friends.filter { $0.status == .outgoing }
    }

    /// People-search results for the add-friend sheet.
    public private(set) var searchResults: [SplitFriend] = []
    public private(set) var isSearching = false

    public func searchUsers(userId: String, query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            searchResults = []
            return
        }
        isSearching = true
        defer { isSearching = false }
        do {
            let results = try await service.searchUsers(matching: trimmed, excluding: userId)
            // Hide existing friends from results.
            let friendIds = Set(friends.map(\.friendUid))
            searchResults = results.filter { !friendIds.contains($0.friendUid) }
        } catch {
            searchResults = []
        }
    }

    public func clearSearch() {
        searchResults = []
    }

    /// Sends a friend request straight from a search result.
    @discardableResult
    public func sendFriendRequest(userId: String, friend: SplitFriend) async -> Bool {
        do {
            let pending = try await service.sendFriendRequest(userId: userId, friendUid: friend.friendUid)
            if !friends.contains(where: { $0.friendUid == pending.friendUid }) {
                friends.append(pending)
            }
            searchResults.removeAll { $0.friendUid == pending.friendUid }
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    @discardableResult
    public func sendFriendRequest(userId: String, email: String) async -> Bool {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.contains("@") else {
            errorMessage = "Enter a valid email address."
            return false
        }
        do {
            let pending = try await service.sendFriendRequest(userId: userId, email: trimmed)
            if !friends.contains(where: { $0.friendUid == pending.friendUid }) {
                friends.append(pending)
            }
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    /// Accepts an incoming request — both sides become mutual friends.
    @discardableResult
    public func acceptFriendRequest(userId: String, friendUid: String) async -> Bool {
        do {
            try await service.respondToFriendRequest(userId: userId, friendUid: friendUid, accept: true)
            if let index = friends.firstIndex(where: { $0.friendUid == friendUid }) {
                friends[index].status = .accepted
            }
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    /// Declines an incoming request (or cancels one you sent) — the edge
    /// disappears from both sides.
    @discardableResult
    public func declineFriendRequest(userId: String, friendUid: String) async -> Bool {
        do {
            try await service.respondToFriendRequest(userId: userId, friendUid: friendUid, accept: false)
            friends.removeAll { $0.friendUid == friendUid }
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    // MARK: - Shared expenses

    /// Adds a shared expense. `splits` empty → equal split across participants.
    /// Adds a shared expense. `splits` empty → equal split across participants.
    ///
    /// `exchangeRate` is the rate from `currency` → the ledger's settlement
    /// currency, FROZEN onto the expense. It's only needed when the expense
    /// currency differs from the settlement currency (a group whose currency
    /// differs from this expense's). Same-currency expenses ignore it.
    @discardableResult
    public func addExpense(
        userId: String,
        description: String,
        amount: Decimal,
        currency: String,
        paidBy: String,
        participants: [String],
        splits: [String: Decimal] = [:],
        groupId: String? = nil,
        exchangeRate: Decimal? = nil
    ) async -> Bool {
        let cleanDescription = String(description.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !cleanDescription.isEmpty else {
            errorMessage = "Add a description."
            return false
        }
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return false
        }
        // One seat per person: a duplicated uid ([A, victim, victim]) makes
        // devices disagree on shares. Dedupe preserving order.
        var seenUids = Set<String>()
        let participants = participants.filter { seenUids.insert($0).inserted }
        guard participants.count >= 2 else {
            errorMessage = "Pick at least one friend to split with."
            return false
        }
        // A closed trip is an archive, not a ledger — refuse late bills
        // here, kindly, before the server does it coldly.
        if let groupId, let group = groups.first(where: { $0.id == groupId }), group.isClosed {
            errorMessage = "This trip is closed — reopen it to add new bills."
            return false
        }
        // Double-tap guard: an identical submission is ignored while the
        // first is still in flight, so nobody gets charged twice.
        let submissionKey = "\(paidBy)|\(amount)|\(participants.sorted().joined(separator: ","))"
        guard inFlightExpenseSubmissions.insert(submissionKey).inserted else { return false }
        defer { inFlightExpenseSubmissions.remove(submissionKey) }

        let resolvedSplits = splits.isEmpty
            ? SplitExpense.equalSplit(
                amount: amount, participants: participants, payer: paidBy,
                currencyCode: currency
              )
            : splits

        // No negative shares: a below-zero share can pass the sum check by
        // balancing an inflated one, then breaks conservation when the
        // calculator clamps it. Reject up front.
        guard resolvedSplits.values.allSatisfy({ $0 >= 0 }) else {
            errorMessage = "Shares can't be negative."
            return false
        }

        // Custom splits must add up.
        let total = resolvedSplits.values.reduce(Decimal(0), +)
        // Tolerance is ONE payable unit of the expense's own currency: a
        // difference smaller than that is unrepresentable rounding, anything
        // at or above it is a real discrepancy. A flat 0.01 let a KWD bill
        // lose nine fils and rejected whole-yen JPY rounding.
        guard Self.magnitude(total - amount) < Self.dust(currency) else {
            errorMessage = "Shares don't add up to the total."
            return false
        }

        // Settlement currency snapshot: a group settles in its own currency;
        // an ad-hoc split settles in the expense's own currency (no forced
        // conversion). The rate is frozen now so the debt can't drift later.
        let groupCurrency = groupId.flatMap { id in groups.first(where: { $0.id == id })?.currency }
        let settlementCurrency = (groupCurrency?.isEmpty == false) ? groupCurrency! : currency
        let frozenRate: Decimal
        if settlementCurrency.caseInsensitiveCompare(currency) == .orderedSame {
            frozenRate = 1
        } else {
            // Missing/invalid rate falls back to 1 — the original amount is
            // still preserved, and the user can correct via an expense edit.
            frozenRate = (exchangeRate ?? 0) > 0 ? exchangeRate! : 1
        }

        let expense = SplitExpense(
            id: makeId(),
            description: cleanDescription,
            amount: amount,
            currency: currency,
            paidBy: paidBy,
            participants: participants,
            splitAmounts: resolvedSplits,
            groupId: groupId,
            createdBy: userId,
            settlementCurrency: settlementCurrency,
            fxRateToSettlement: frozenRate,
            revision: 1
        )

        do {
            try await service.addSplitExpense(expense)
            // Insert-if-absent: the group's live listener may have already
            // delivered this doc — a second copy would double every share.
            if !expenses.contains(where: { $0.id == expense.id }) {
                ledgerStore.expenses.insert(expense, at: 0)
            }
            recomputeBalances(currentUid: userId)
            errorMessage = nil
            AnalyticsTracker.shared.track(.splitExpenseAdded(
                participantCount: participants.count,
                isGroup: groupId != nil,
                customSplit: !splits.isEmpty
            ))
            return true
        } catch {
            // OFFLINE TRIP MODE: no signal doesn't lose the bill. Keep it
            // locally when the queue accepts it, while being honest if disk
            // persistence is unavailable.
            if isLikelyOfflineError(error) {
                if !expenses.contains(where: { $0.id == expense.id }) {
                    ledgerStore.expenses.insert(expense, at: 0)
                }
                let queueResult = await parkOffline(
                    userId: userId,
                    write: SplitPendingWrite(userId: userId, expense: expense)
                )
                recomputeBalances(currentUid: userId)
                switch queueResult {
                case .persisted, .alreadyDurable:
                    errorMessage = nil
                    return true
                case .memoryOnly:
                    errorMessage = "This is only kept in memory and will be lost if the app closes. Keep SpendWise open until you're online."
                    return true
                case .rejected:
                    ledgerStore.expenses.removeAll { $0.id == expense.id }
                    recomputeBalances(currentUid: userId)
                    errorMessage = "This couldn't be queued for sync. Try again when you're online."
                    return false
                }
            }
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    /// Updates an existing shared expense in place. Mirrors `addExpense`'s
    /// validation/split-resolution/FX-freeze logic, but overwrites the
    /// expense at `expenseId` instead of creating a new one. `id`,
    /// `createdBy`, and `createdAt` are preserved from the original —
    /// editing an expense doesn't change who logged it or when.
    @discardableResult
    public func updateExpense(
        userId: String,
        expenseId: String,
        description: String,
        amount: Decimal,
        currency: String,
        paidBy: String,
        participants: [String],
        splits: [String: Decimal] = [:],
        groupId: String? = nil,
        exchangeRate: Decimal? = nil
    ) async -> Bool {
        guard let original = expenses.first(where: { $0.id == expenseId }) else {
            errorMessage = "We could not find that expense — pull to refresh."
            return false
        }
        // Only the person who recorded a bill can rewrite it — same rule
        // the server enforces, said politely on-device.
        guard original.createdBy == userId else {
            errorMessage = "Only \(displayName(for: original.createdBy, currentUserId: userId)) can edit this bill."
            return false
        }
        // NO GHOSTS: people may only leave a group settled, so history that
        // references a former member is balanced — and frozen. Rewriting it
        // (or roping a non-member into the new version) would hand debt to
        // someone with no seat in the group anymore.
        if involvesFormerMember(uids: original.participants + [original.paidBy], groupId: original.groupId) {
            errorMessage = "This bill includes someone who has since left the group, so it can't be edited."
            return false
        }
        if involvesFormerMember(uids: participants + [paidBy], groupId: groupId ?? original.groupId) {
            errorMessage = "Everyone on a group bill has to be a current member of the group."
            return false
        }

        let cleanDescription = String(description.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !cleanDescription.isEmpty else {
            errorMessage = "Add a description."
            return false
        }
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return false
        }
        // Same one-seat-per-person rule `addExpense` applies. This path had no
        // dedupe: its only caller happens to pass set-derived input, so it was
        // never reachable — but the two write paths disagreeing on a money
        // invariant is exactly the kind of asymmetry that becomes a live bug
        // the first time someone wires up a new caller.
        var seenUids = Set<String>()
        let participants = participants.filter { seenUids.insert($0).inserted }
        guard participants.count >= 2 else {
            errorMessage = "Pick at least one friend to split with."
            return false
        }

        let resolvedSplits = splits.isEmpty
            ? SplitExpense.equalSplit(
                amount: amount, participants: participants, payer: paidBy,
                currencyCode: currency
              )
            : splits

        // Same negative-share door as addExpense — edits are writes too.
        guard resolvedSplits.values.allSatisfy({ $0 >= 0 }) else {
            errorMessage = "Shares can't be negative."
            return false
        }

        let total = resolvedSplits.values.reduce(Decimal(0), +)
        // Tolerance is ONE payable unit of the expense's own currency: a
        // difference smaller than that is unrepresentable rounding, anything
        // at or above it is a real discrepancy. A flat 0.01 let a KWD bill
        // lose nine fils and rejected whole-yen JPY rounding.
        guard Self.magnitude(total - amount) < Self.dust(currency) else {
            errorMessage = "Shares don't add up to the total."
            return false
        }

        // AN EDIT NEVER MOVES A BILL. Several edit sheets (home feed, friend
        // history) open without group context and pass nil — writing that
        // verbatim ripped the bill out of its group, vanishing it from the
        // group ledger and resetting its FX snapshot, from a routine typo
        // fix. nil means "unchanged", never "remove from group".
        let resolvedGroupId = groupId ?? original.groupId
        let groupCurrency = resolvedGroupId.flatMap { id in groups.first(where: { $0.id == id })?.currency }
        let settlementCurrency = (groupCurrency?.isEmpty == false) ? groupCurrency! : currency
        let frozenRate: Decimal
        if settlementCurrency.caseInsensitiveCompare(currency) == .orderedSame {
            frozenRate = 1
        } else {
            frozenRate = (exchangeRate ?? 0) > 0 ? exchangeRate! : 1
        }

        let updated = SplitExpense(
            id: original.id,
            description: cleanDescription,
            amount: amount,
            currency: currency,
            paidBy: paidBy,
            participants: participants,
            splitAmounts: resolvedSplits,
            groupId: resolvedGroupId,
            createdBy: original.createdBy,
            createdAt: original.createdAt,
            settlementCurrency: settlementCurrency,
            fxRateToSettlement: frozenRate,
            revision: original.resolvedRevision + 1
        )

        do {
            try await service.updateSplitExpense(updated)
            // `upsert` rather than index assignment: `expenses` is a read-only
            // view onto `ledgerStore`, and upsert also re-applies the canonical
            // dedupe-and-order rules instead of trusting a stale index.
            ledgerStore.upsert(expense: updated)
            recomputeBalances(currentUid: userId)
            errorMessage = nil
            // Bridge reconciliation: if a personal expense is linked to this
            // record, its stored share must follow the edit. Still involved →
            // new share (0 is valid: fully covered). No longer involved →
            // unlink (nil).
            let stillInvolved = updated.paidBy == userId || updated.participants.contains(userId)
            await onSplitRecordChanged?(
                expenseId,
                userId,
                stillInvolved ? (updated.splitAmounts[userId] ?? 0) : nil
            )
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    @discardableResult
    public func deleteExpense(userId: String, expenseId: String) async -> Bool {
        // NO GHOSTS: deleting a bill that involves someone who left (settled)
        // would unbalance them retroactively — the bill's other side already
        // paid or was paid against it. Frozen, same as edits.
        if let expense = expenses.first(where: { $0.id == expenseId }),
           involvesFormerMember(uids: expense.participants + [expense.paidBy], groupId: expense.groupId) {
            errorMessage = "This bill includes someone who has since left the group, so it can't be deleted."
            return false
        }
        do {
            try await service.deleteSplitExpense(id: expenseId)
            markDeleted(expenseId)
            ledgerStore.expenses.removeAll { $0.id == expenseId }
            recomputeBalances(currentUid: userId)
            // Bridge reconciliation: the split record is gone — any personal
            // expense linked to it must unlink so budgets count the full
            // amount again.
            await onSplitRecordChanged?(expenseId, userId, nil)
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    // MARK: - Settling

    /// Payments that look like the SAME real-world handover recorded more
    /// than once: clusters of ≥2 settlements sharing parties, amount,
    /// currency and scope, all inside a 6-hour window — the fingerprint of
    /// a retried settle or of both parties recording the same payment.
    /// Monthly rent-style repeats fall outside the window and never flag.
    /// The FIRST record is the one to keep; the rest are offered for
    /// removal, never removed automatically — this is the user's money
    /// story, and the app only points, the user decides.
    public struct DuplicatePaymentCluster: Identifiable, Equatable {
        public let keep: SplitSettlement
        public let duplicates: [SplitSettlement]
        public var id: String { keep.id }
    }

    public func suspectedDuplicatePayments(currentUid: String) -> [DuplicatePaymentCluster] {
        var byKey: [String: [SplitSettlement]] = [:]
        for doc in settlements where doc.fromUid == currentUid || doc.toUid == currentUid {
            let key = "\(doc.fromUid)|\(doc.toUid)|\(doc.amount)|\(doc.resolvedSettlementCurrency)|\(doc.groupId ?? "")"
            byKey[key, default: []].append(doc)
        }
        var clusters: [DuplicatePaymentCluster] = []
        for docs in byKey.values where docs.count >= 2 {
            let sorted = docs.sorted { $0.createdAt < $1.createdAt }
            guard let first = sorted.first, let last = sorted.last,
                  last.createdAt.timeIntervalSince(first.createdAt) < 6 * 3600 else { continue }
            clusters.append(DuplicatePaymentCluster(keep: first, duplicates: Array(sorted.dropFirst())))
        }
        return clusters.sorted { $0.keep.createdAt > $1.keep.createdAt }
    }

    /// Deletes a recorded payment — the undo for a mistaken settle or
    /// mark-paid. Creator-only (mirrors the server rule), optimistic with
    /// rollback: the ledger updates instantly, failure restores it with words.
    @discardableResult
    public func deleteSettlement(userId: String, settlementId: String) async -> Bool {
        guard let index = settlements.firstIndex(where: { $0.id == settlementId }) else { return false }
        let settlement = settlements[index]
        // RECOURSE: the two people ON the payment may delete it, as well as
        // whoever recorded it — a payment forged in your name must be
        // removable by you, not only by the forger.
        let isParty = settlement.fromUid == userId || settlement.toUid == userId
        guard settlement.createdBy == userId || isParty else {
            errorMessage = "Only the people on this payment can delete it."
            return false
        }
        // NO GHOSTS: this payment may be the very thing that let someone
        // leave settled. Undoing it after they're gone reopens a debt with
        // a person who no longer has a seat in the group.
        guard !involvesFormerMember(uids: [settlement.fromUid, settlement.toUid], groupId: settlement.groupId) else {
            errorMessage = "This payment involves someone who has since left the group, so it can't be deleted."
            return false
        }
        ledgerStore.settlements.remove(at: index)
        markDeleted(settlementId)
        recomputeBalances(currentUid: userId)
        errorMessage = nil
        do {
            try await SyncStatusCenter.shared.track {
                try await service.deleteSettlement(id: settlementId)
            }
            return true
        } catch {
            recentlyDeletedIds[settlementId] = nil
            if !settlements.contains(where: { $0.id == settlementId }) {
                ledgerStore.settlements.insert(settlement, at: min(index, settlements.count))
            }
            recomputeBalances(currentUid: userId)
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
    }

    // MARK: - Settling (Splitwise semantics)
    //
    // A settlement is a payment between two people. Balances live in scopes:
    // each group is its own ledger, plus one non-group ledger. A payment
    // recorded from the friend level is ALLOCATED across the scopes that
    // carry the debt — otherwise the overall balance zeroes while a group
    // still shows "owes you", inviting a second settle that double-pays.

    /// Net with `friendUid` inside one scope (a group id, or nil = non-group)
    /// for a single settlement currency. Cross-currency nets are never mixed.
    /// All currency nets with `friendUid` inside one scope, read in the
    /// SCOPE'S OWN semantics, because these numbers decide where a payment
    /// is recorded. A simplified group's debt to a friend is a net-graph
    /// edge that may have no pairwise counterpart at all; reading it
    /// pairwise made the home rail's Settle allocate the money as a
    /// friend-level leftover — friend balance cleared, group stayed open,
    /// Close Trip blocked, and a later in-group mark-paid double-counted
    /// the payment. Group scopes therefore read the viewer's edges from
    /// the ONE debt engine (`openDebts`); only the non-group scope (and
    /// orphaned docs whose group is unknown) reads pairwise docs directly.
    private func scopedNetsByCurrency(with friendUid: String, currentUid: String, scope: String?) -> [String: Decimal] {
        if let scope, let group = groups.first(where: { $0.id == scope }) {
            var nets: [String: Decimal] = [:]
            for debt in openDebts(in: group) {
                if debt.fromUid == friendUid && debt.toUid == currentUid {
                    nets[debt.currency, default: 0] += debt.amount
                }
                if debt.fromUid == currentUid && debt.toUid == friendUid {
                    nets[debt.currency, default: 0] -= debt.amount
                }
            }
            return nets.filter { Self.magnitude($0.value) >= Self.dust($0.key) }
        }
        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: currentUid,
            expenses: expenses.filter { $0.groupId == scope },
            settlements: settlements.filter { $0.groupId == scope }
        )
        var nets: [String: Decimal] = [:]
        for (currency, map) in byCurrency {
            if let net = map[friendUid], Self.magnitude(net) >= Self.dust(currency) {
                nets[currency] = net
            }
        }
        return nets
    }

    private func scopedNet(with friendUid: String, currentUid: String, scope: String?, currency: String) -> Decimal {
        scopedNetsByCurrency(with: friendUid, currentUid: currentUid, scope: scope)[currency] ?? 0
    }

    /// Every scope that has any shared history with this friend.
    private func scopes(with friendUid: String) -> [String?] {
        var found = Set<String?>([nil])
        for expense in expenses where expense.participants.contains(friendUid) {
            found.insert(expense.groupId)
        }
        for settlement in settlements
        where settlement.fromUid == friendUid || settlement.toUid == friendUid {
            found.insert(settlement.groupId)
        }
        return Array(found)
    }

    /// One slice of a friend balance: which ledger it lives in, its currency,
    /// and its net in that currency.
    public struct BalanceSlice: Identifiable, Equatable {
        public let groupId: String?
        public let groupName: String?
        public let net: Decimal
        public let currency: String

        public var id: String { "\(groupId ?? "personal")#\(currency)" }

        public init(groupId: String?, groupName: String?, net: Decimal, currency: String = "") {
            self.groupId = groupId
            self.groupName = groupName
            self.net = net
            self.currency = currency
        }
    }

    /// One signed source line behind a friend/group balance.
    /// Positive = this increased what the friend owes you; negative = this
    /// reduced it or moved the relationship toward you owing them.
    public struct BalanceExplanationLine: Identifiable, Equatable {
        public enum Kind: Equatable {
            case expense
            case settlement
            /// A simplified group's contribution to a friend balance: the
            /// viewer's NET-GRAPH edge with the friend, as one line. Its
            /// individual docs are pairwise history that deliberately no
            /// longer maps to who-pays-whom, so they must never be listed
            /// under a net headline.
            case netEdge
        }

        public let id: String
        public let kind: Kind
        public let title: String
        public let context: String
        public let amount: Decimal
        public let currency: String
        public let date: Date

        public init(
            id: String,
            kind: Kind,
            title: String,
            context: String,
            amount: Decimal,
            currency: String,
            date: Date
        ) {
            self.id = id
            self.kind = kind
            self.title = title
            self.context = context
            self.amount = amount
            self.currency = currency
            self.date = date
        }
    }

    /// Where a friend balance comes from — per-group nets plus the personal
    /// (non-group) net, split by currency, largest first. Each (friend,
    /// currency) total is the sum of its same-currency slices.
    public func balanceBreakdown(with friendUid: String, currentUid: String) -> [BalanceSlice] {
        // Each scope's slice comes from the ONE engine in that scope's own
        // semantics — a simplified group contributes its net-graph edge,
        // never raw pairwise rows, so the slices sum exactly to the hero
        // balance built by `recomputeBalances`.
        var slices: [BalanceSlice] = []
        for scope in scopes(with: friendUid) {
            for (currency, net) in scopedNetsByCurrency(with: friendUid, currentUid: currentUid, scope: scope) {
                slices.append(BalanceSlice(
                    groupId: scope,
                    groupName: groupName(for: scope),
                    net: net,
                    currency: currency
                ))
            }
        }
        return slices.sorted { abs($0.net) > abs($1.net) }
    }

    /// Exact line items behind one friend balance, optionally scoped to a group.
    /// This mirrors `SplitBalanceCalculator` so the "Why?" sheet reconciles with
    /// the number shown in friend and group balance cards.
    public func balanceExplanation(
        with friendUid: String,
        currentUid: String,
        currency: String,
        scope: String? = nil,
        includeAllScopes: Bool = true,
        excludingGroupIds: Set<String> = []
    ) -> [BalanceExplanationLine] {
        let expenseLines = expenses.compactMap { expense -> BalanceExplanationLine? in
            guard (includeAllScopes || expense.groupId == scope),
                  expense.groupId.map({ !excludingGroupIds.contains($0) }) ?? true,
                  expense.resolvedSettlementCurrency == currency else { return nil }

            let title = expense.description.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle = title.isEmpty ? "Shared expense" : title
            let ledgerName = ledgerDisplayName(for: expense.groupId)

            if expense.paidBy == currentUid, expense.participants.contains(friendUid) {
                let amount = max(expense.splitAmounts[friendUid] ?? 0, 0) * expense.resolvedRate
                guard amount > 0 else { return nil }
                return BalanceExplanationLine(
                    id: "expense-\(expense.id)-owed",
                    kind: .expense,
                    title: displayTitle,
                    context: "You paid · \(ledgerName)",
                    amount: amount,
                    currency: currency,
                    date: expense.createdAt
                )
            }

            if expense.paidBy == friendUid, expense.participants.contains(currentUid) {
                let amount = max(expense.splitAmounts[currentUid] ?? 0, 0) * expense.resolvedRate
                guard amount > 0 else { return nil }
                return BalanceExplanationLine(
                    id: "expense-\(expense.id)-you-owe",
                    kind: .expense,
                    title: displayTitle,
                    context: "\(displayName(for: friendUid, currentUserId: currentUid)) paid · \(ledgerName)",
                    amount: -amount,
                    currency: currency,
                    date: expense.createdAt
                )
            }

            return nil
        }

        let settlementLines = settlements.compactMap { settlement -> BalanceExplanationLine? in
            guard (includeAllScopes || settlement.groupId == scope),
                  settlement.groupId.map({ !excludingGroupIds.contains($0) }) ?? true,
                  settlement.resolvedSettlementCurrency == currency else { return nil }

            let amount = max(settlement.amount, 0) * settlement.resolvedRate
            guard amount > 0 else { return nil }
            let note = settlement.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = note.isEmpty ? "Settlement" : note
            let ledgerName = ledgerDisplayName(for: settlement.groupId)
            let friendName = displayName(for: friendUid, currentUserId: currentUid)

            if settlement.fromUid == currentUid, settlement.toUid == friendUid {
                return BalanceExplanationLine(
                    id: "settlement-\(settlement.id)-you-paid",
                    kind: .settlement,
                    title: title,
                    context: "You paid \(friendName) · \(ledgerName)",
                    amount: amount,
                    currency: currency,
                    date: settlement.createdAt
                )
            }

            if settlement.fromUid == friendUid, settlement.toUid == currentUid {
                return BalanceExplanationLine(
                    id: "settlement-\(settlement.id)-friend-paid",
                    kind: .settlement,
                    title: title,
                    context: "\(friendName) paid you · \(ledgerName)",
                    amount: -amount,
                    currency: currency,
                    date: settlement.createdAt
                )
            }

            return nil
        }

        return (expenseLines + settlementLines)
            .filter { Self.magnitude($0.amount) >= Self.dust($0.currency) }
            .sorted { $0.date > $1.date }
    }

    /// The friend-level "Why?" — every line behind one (friend, currency)
    /// balance, honoring EACH SCOPE'S OWN semantics. Pairwise scopes list
    /// their raw docs; a simplified group contributes exactly ONE line: the
    /// viewer's net-graph edge with this friend (the same edge
    /// `recomputeBalances` publishes). Listing a simplified group's docs
    /// pairwise here put pairwise math under a net headline — lines that
    /// could not sum to the number on screen. These do, exactly.
    public func friendBalanceExplanation(
        with friendUid: String,
        currentUid: String,
        currency: String
    ) -> [BalanceExplanationLine] {
        let simplifiedIds = Set(groups.filter { $0.simplifyDebts == true }.map(\.id))
        var lines = balanceExplanation(
            with: friendUid,
            currentUid: currentUid,
            currency: currency,
            excludingGroupIds: simplifiedIds
        )
        for group in groups where group.simplifyDebts == true {
            let edge = scopedNetsByCurrency(
                with: friendUid, currentUid: currentUid, scope: group.id
            )[currency] ?? 0
            guard Self.magnitude(edge) >= Self.dust(currency) else { continue }
            lines.append(BalanceExplanationLine(
                id: "net-edge-\(group.id)-\(friendUid)-\(currency)",
                kind: .netEdge,
                title: group.name,
                context: "Simplified group — your net with \(displayName(for: friendUid, currentUserId: currentUid)) here",
                amount: edge,
                currency: currency,
                date: groupActivity(group).first?.date ?? group.createdAt
            ))
        }
        return lines.sorted { $0.date > $1.date }
    }

    /// NET MATH for a simplified group's "Why?" sheet. A simplified balance
    /// row is an edge of the net graph — "you owe C" can exist because you
    /// owe B pairwise — so listing only the docs between the two people can
    /// NEVER reconcile with the number on screen. What does reconcile is
    /// your NET position in the room: every doc that moves it, whoever the
    /// counterpart was. Positive = toward the group owing you. The lines
    /// sum exactly to your net in `currency`.
    public func groupNetExplanation(
        in group: SplitGroup,
        currentUid: String,
        currency: String
    ) -> [BalanceExplanationLine] {
        let expenseLines = expenses.compactMap { expense -> BalanceExplanationLine? in
            guard expense.groupId == group.id,
                  expense.resolvedSettlementCurrency == currency else { return nil }
            let title = expense.description.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle = title.isEmpty ? "Shared expense" : title

            if expense.paidBy == currentUid {
                // You fronted the room: others' shares move your net up.
                let othersShare = expense.participants
                    .filter { $0 != currentUid }
                    .reduce(Decimal(0)) { $0 + max(expense.splitAmounts[$1] ?? 0, 0) }
                    * expense.resolvedRate
                guard othersShare > 0 else { return nil }
                return BalanceExplanationLine(
                    id: "net-expense-\(expense.id)-you-paid",
                    kind: .expense,
                    title: displayTitle,
                    context: "You paid — others' shares",
                    amount: othersShare,
                    currency: currency,
                    date: expense.createdAt
                )
            }

            if expense.participants.contains(currentUid) {
                let myShare = max(expense.splitAmounts[currentUid] ?? 0, 0) * expense.resolvedRate
                guard myShare > 0 else { return nil }
                return BalanceExplanationLine(
                    id: "net-expense-\(expense.id)-your-share",
                    kind: .expense,
                    title: displayTitle,
                    context: "\(displayName(for: expense.paidBy, currentUserId: currentUid)) paid — your share",
                    amount: -myShare,
                    currency: currency,
                    date: expense.createdAt
                )
            }
            return nil
        }

        let settlementLines = settlements.compactMap { settlement -> BalanceExplanationLine? in
            guard settlement.groupId == group.id,
                  settlement.resolvedSettlementCurrency == currency else { return nil }
            let amount = max(settlement.amount, 0) * settlement.resolvedRate
            guard amount > 0 else { return nil }
            let note = settlement.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = note.isEmpty ? "Settlement" : note

            if settlement.fromUid == currentUid {
                return BalanceExplanationLine(
                    id: "net-settlement-\(settlement.id)-you-paid",
                    kind: .settlement,
                    title: title,
                    context: "You paid \(displayName(for: settlement.toUid, currentUserId: currentUid))",
                    amount: amount,
                    currency: currency,
                    date: settlement.createdAt
                )
            }
            if settlement.toUid == currentUid {
                return BalanceExplanationLine(
                    id: "net-settlement-\(settlement.id)-paid-you",
                    kind: .settlement,
                    title: title,
                    context: "\(displayName(for: settlement.fromUid, currentUserId: currentUid)) paid you",
                    amount: -amount,
                    currency: currency,
                    date: settlement.createdAt
                )
            }
            return nil
        }

        return (expenseLines + settlementLines)
            .filter { Self.magnitude($0.amount) >= Self.dust($0.currency) }
            .sorted { $0.date > $1.date }
    }

    /// Records a payment between you and a friend. The amount is capped at
    /// what's actually owed (paying "extra" can't flip the direction), and
    /// it's distributed across the group / non-group ledgers that carry the
    /// debt, largest first — so every screen agrees the moment it's recorded.
    @discardableResult
    /// What is actually outstanding with this friend in `currency`, as a
    /// positive magnitude. Nil when nothing is owed either way.
    ///
    /// Callers use this to detect an overpayment BEFORE recording it, so the
    /// user can be asked rather than surprised — see `settleWithFriend`.
    public func outstandingBalance(
        userId: String,
        friendUid: String,
        currency: String
    ) -> Decimal? {
        let net = scopes(with: friendUid)
            .map { scopedNet(with: friendUid, currentUid: userId, scope: $0, currency: currency) }
            .reduce(Decimal(0), +)
        return net == 0 ? nil : abs(net)
    }

    /// Records a payment against this friend's balance.
    ///
    /// CAPPED BY DEFAULT. The amount is clamped to what is actually
    /// outstanding unless `allowingOverpayment` is true. Overpaying is real
    /// ("no change, take 500") and stays possible — but it has to be asked
    /// for, because the failure mode of the uncapped version was a typo:
    /// entering 999 instead of 9.99 against a 20 debt silently recorded 999,
    /// cleared the 20, and left the friend owing 979 in the other direction
    /// with nothing on screen to say a reversal had happened.
    ///
    /// The UI calls `outstandingBalance` first and confirms when the entered
    /// amount exceeds it, then re-calls with `allowingOverpayment: true`.
    public func settleWithFriend(
        userId: String,
        friendUid: String,
        amount requestedAmount: Decimal,
        currency: String,
        allowingOverpayment: Bool = false
    ) async -> Bool {
        // A payment settles ONE currency at a time (the balance being cleared).
        // Within that currency it's spread across the scopes that carry the
        // debt, so every screen agrees the moment it's recorded.
        let targetCurrency = currency
        let positions = scopes(with: friendUid)
            .map { (scope: $0, net: scopedNet(with: friendUid, currentUid: userId, scope: $0, currency: targetCurrency)) }
            .filter { $0.net != 0 }
        let overall = positions.reduce(Decimal(0)) { $0 + $1.net }
        guard overall != 0 else {
            errorMessage = "You're already settled up."
            return false
        }

        let theyPayYou = overall > 0
        var remaining = max(requestedAmount, 0)
        guard remaining > 0 else {
            errorMessage = "Enter a valid amount."
            return false
        }
        // Clamp unless the caller has explicitly confirmed an overpayment.
        // Uncapped, a mistyped amount flipped the balance silently; the
        // surplus is still allowed, it just has to be deliberate.
        if !allowingOverpayment {
            remaining = min(remaining, abs(overall))
        }

        let targets = positions
            .filter { theyPayYou ? $0.net > 0 : $0.net < 0 }
            .sorted { abs($0.net) > abs($1.net) }

        // RULES-WRITABLE SCOPES ONLY. Ledger docs can outlive their group —
        // the group deleted on another device, a party off the roster, a
        // trip closed — and the server validates every group settlement
        // against the group doc itself (a rules `get()` + roster check).
        // One unwritable scope used to bounce the ENTIRE settle as
        // "You do not have permission to do that." The debt in those scopes
        // is still real; it settles at FRIEND level below, where the
        // accepted friendship is what authorizes the write — and the friend
        // balance nets across all docs, so it still zeroes correctly.
        func scopeWritable(_ scope: String?) -> Bool {
            guard let scope else { return true }
            guard let group = groups.first(where: { $0.id == scope }) else { return false }
            return !group.isClosed
                && group.memberUids.contains(userId)
                && group.memberUids.contains(friendUid)
        }
        let sliceTargets = targets.filter { scopeWritable($0.scope) }

        // ALL-OR-NOTHING: build every slice first, then land them as ONE
        // atomic write. The old slice-by-slice loop could fail midway and
        // leave a payment half-recorded — some ledgers cleared, others not.
        var docs: [SplitSettlement] = []
        for target in sliceTargets {
            guard remaining > 0 else { break }
            let slice = min(remaining, abs(target.net))
            guard let doc = makeValidatedSettlement(
                userId: userId,
                fromUid: theyPayYou ? friendUid : userId,
                toUid: theyPayYou ? userId : friendUid,
                amount: slice,
                currency: targetCurrency,
                groupId: target.scope
            ) else { return false }
            docs.append(doc)
            remaining -= slice
        }

        // Whatever's left lands as ONE friend-level payment: genuine
        // overpayment ("no change, take 500") AND debt that lives in scopes
        // the server won't accept a group write for (orphaned / closed /
        // ex-member groups, filtered above). Both are real money; neither
        // may be dropped.
        if remaining > 0 {
            guard let doc = makeValidatedSettlement(
                userId: userId,
                fromUid: theyPayYou ? friendUid : userId,
                toUid: theyPayYou ? userId : friendUid,
                amount: remaining,
                currency: targetCurrency,
                groupId: nil
            ) else { return false }
            docs.append(doc)
        }

        return await commitSettlements(userId: userId, docs)
    }

    /// Closes a group: SYNC HONESTY — the archive lands instantly, the
    /// network confirms behind the strip, and failure reopens it with words.
    @discardableResult
    public func closeGroup(userId: String, groupId: String) async -> Bool {
        guard let index = groups.firstIndex(where: { $0.id == groupId }) else { return false }
        let previous = groups[index]
        guard previous.createdBy == userId else {
            errorMessage = "Only the group's creator can close it."
            return false
        }

        groups[index].statusRawValue = "closed"
        groups[index].closedAt = Date()
        groups[index].closedBy = userId

        // AWAITED, NOT DETACHED — see SavingsGoalViewModel. Callers
        // treat this Bool as confirmation that the group changed.
        do {
            try await SyncStatusCenter.shared.track {
                try await service.setGroupStatus(id: groupId, closed: true, actorUid: userId)
            }
            return true
        } catch {
            if let currentIndex = groups.firstIndex(where: { $0.id == groupId }) {
                groups[currentIndex] = previous
            }
            errorMessage = "Couldn't close the group. Try again in a moment."
            return false
        }
    }

    @discardableResult
    public func reopenGroup(userId: String, groupId: String) async -> Bool {
        guard let index = groups.firstIndex(where: { $0.id == groupId }) else { return false }
        let previous = groups[index]
        guard previous.createdBy == userId else {
            errorMessage = "Only the group's creator can reopen it."
            return false
        }

        groups[index].statusRawValue = "active"
        groups[index].closedAt = nil
        groups[index].closedBy = nil

        // AWAITED, NOT DETACHED — see SavingsGoalViewModel. Callers
        // treat this Bool as confirmation that the group changed.
        do {
            try await SyncStatusCenter.shared.track {
                try await service.setGroupStatus(id: groupId, closed: false, actorUid: userId)
            }
            return true
        } catch {
            if let currentIndex = groups.firstIndex(where: { $0.id == groupId }) {
                groups[currentIndex] = previous
            }
            errorMessage = "Couldn't reopen the group. Try again in a moment."
            return false
        }
    }

    /// A settlement's id derived from its content + a 10-second time bucket.
    /// Two identical taps (same parties/amount/currency/group inside the
    /// window) produce the SAME id, so the optimistic insert-if-absent AND
    /// the server `setData(documentId:)` both collapse them to one doc —
    /// duplicate payments become impossible, not just unlikely. Distinct
    /// real payments (different amount, or >10s apart) get distinct ids.
    static func deterministicSettlementId(
        fromUid: String,
        toUid: String,
        amount: Decimal,
        currency: String,
        groupId: String?,
        makeId: () -> String,
        now: Date = Date()
    ) -> String {
        let bucket = Int(now.timeIntervalSince1970 / 10)
        let cents = NSDecimalNumber(decimal: amount * 100).intValue
        // STABLE across launches and devices (FNV-1a). Swift's Hasher is
        // seeded per process, which quietly voided the "same payment can't
        // record twice" promise the moment a second device or a relaunch
        // was involved — iPhone + iPad settling the same debt in the same
        // window produced two different ids, and two payments.
        let key = "\(fromUid)|\(toUid)|\(cents)|\(currency)|\(groupId ?? "")|\(bucket)"
        var digest: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            digest ^= UInt64(byte)
            digest = digest &* 0x100000001b3
        }
        // Prefix marks provenance; the makeId fallback keeps tests that inject
        // a fixed id (e.g. "s1") working unchanged.
        let injected = makeId()
        if injected.count <= 8 { return injected }   // test-injected short id
        return "set_\(String(digest, radix: 36))"
    }

    public func recordSettlement(
        userId: String,
        fromUid: String,
        toUid: String,
        amount: Decimal,
        currency: String,
        note: String? = nil,
        groupId: String? = nil
    ) async -> Bool {
        guard let settlement = makeValidatedSettlement(
            userId: userId, fromUid: fromUid, toUid: toUid,
            amount: amount, currency: currency, note: note, groupId: groupId
        ) else { return false }
        return await commitSettlements(userId: userId, [settlement])
    }

    /// Trust guards: catch bad writes HERE with words, not as an optimistic
    /// ledger flash followed by an opaque server rejection. Returns the
    /// ready-to-write doc, or nil with `errorMessage` explaining why.
    private func makeValidatedSettlement(
        userId: String,
        fromUid: String,
        toUid: String,
        amount: Decimal,
        currency: String,
        note: String? = nil,
        groupId: String? = nil
    ) -> SplitSettlement? {
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return nil
        }
        // A closed trip is an archive: no new payments either.
        if let groupId, let group = groups.first(where: { $0.id == groupId }), group.isClosed {
            errorMessage = "This trip is closed — reopen it to record a payment."
            return nil
        }
        guard amount < 1_000_000_000 else {
            errorMessage = "That amount is too large to record."
            return nil
        }
        guard !fromUid.isEmpty, !toUid.isEmpty, fromUid != toUid else {
            errorMessage = "A payment needs two different people."
            return nil
        }
        if let groupId, let group = groups.first(where: { $0.id == groupId }) {
            guard group.memberUids.contains(fromUid), group.memberUids.contains(toUid) else {
                errorMessage = "Both people must be members of \(group.name)."
                return nil
            }
        }
        let cleanCurrency = currency.trimmingCharacters(in: .whitespaces).uppercased()
        guard !cleanCurrency.isEmpty, cleanCurrency.count <= 8 else {
            errorMessage = "Pick a valid currency."
            return nil
        }
        let id = Self.deterministicSettlementId(
            fromUid: fromUid, toUid: toUid, amount: amount,
            currency: cleanCurrency, groupId: groupId, makeId: makeId
        )
        // BOTH-SIDES GUARD. The deterministic id only collapses identical
        // taps within its 10-second bucket. The double that actually burns
        // people is slower: you record the payment, your friend gets the
        // push and records the SAME handover from their side a minute
        // later — two docs, the balance overshoots and FLIPS ("they owed
        // me 62.50" becomes "I owe 62.50"). An identical payment (same
        // parties, amount, currency, scope) that already exists from the
        // last 10 minutes is almost certainly that — refuse with words.
        // Same-bucket ids pass through: commitSettlements resolves those
        // idempotently as the same doc.
        if let twin = settlements.first(where: { existing in
            existing.id != id
                && existing.fromUid == fromUid
                && existing.toUid == toUid
                && existing.amount == amount
                && existing.resolvedSettlementCurrency == cleanCurrency
                && existing.groupId == groupId
                && Date().timeIntervalSince(existing.createdAt) < 600
        }) {
            let minutes = max(1, Int(Date().timeIntervalSince(twin.createdAt) / 60))
            errorMessage = "This exact payment was already recorded \(minutes) \(minutes == 1 ? "minute" : "minutes") ago — it's counted. Recording it again would double it. If the earlier one is a mistake, delete it from the feed."
            return nil
        }
        return SplitSettlement(
            id: id,
            fromUid: fromUid,
            toUid: toUid,
            amount: amount,
            currency: cleanCurrency,
            note: note.map { String($0.prefix(200)) },
            groupId: groupId,
            createdBy: userId,
            // v1 settles in the balance's own currency, so the paid currency
            // IS the settlement currency (rate 1). The fields exist so a future
            // "pay in a different currency" flow can freeze its own rate.
            settlementCurrency: cleanCurrency,
            fxRateToSettlement: 1
        )
    }

    /// SYNC HONESTY + DOUBLE-COUNT PROOF + ALL-OR-NOTHING: every doc lands
    /// in the local ledger INSTANTLY (insert-if-absent — the group's live
    /// listener may deliver the same doc id first), balances recompute, and
    /// only then does the network confirm — as ONE atomic write. Failure
    /// rolls back EXACTLY the docs this call inserted; offline parks them
    /// all for the flush queue.
    private func commitSettlements(userId: String, _ docs: [SplitSettlement]) async -> Bool {
        guard !docs.isEmpty else { return true }
        var insertedIds: Set<String> = []
        for doc in docs where !settlements.contains(where: { $0.id == doc.id }) {
            ledgerStore.settlements.insert(doc, at: 0)
            insertedIds.insert(doc.id)
        }
        recomputeBalances(currentUid: userId)
        errorMessage = nil

        // CREATE-ONLY SERVER: the rules allow settlements to be created and
        // deleted, never updated. A doc id that already existed locally is
        // already recorded (the live listener delivered it, or it's parked
        // for the offline flush) — re-sending it turns setData into an
        // UPDATE, and the server answers "permission denied" for a payment
        // that's actually fine. Only genuinely new docs go to the network;
        // if everything was already recorded, the settle simply succeeded.
        let toWrite = docs.filter { insertedIds.contains($0.id) }
        guard !toWrite.isEmpty else { return true }
        do {
            try await SyncStatusCenter.shared.track {
                try await service.addSettlements(toWrite)
            }
            for doc in toWrite {
                AnalyticsTracker.shared.track(.settlementCompleted(
                    scope: doc.groupId != nil ? "group" : "friend"
                ))
            }
            return true
        } catch {
            // OFFLINE TRIP MODE: an accepted payment stays recorded and is
            // badged for reconnect. Memory-only acceptance gets an explicit
            // warning; rejected writes are rolled back.
            if isLikelyOfflineError(error) {
                var memoryOnly = false
                var rejectedIds = Set<String>()
                for doc in toWrite {
                    let queueResult = await parkOffline(
                        userId: userId,
                        write: SplitPendingWrite(userId: userId, settlement: doc)
                    )
                    switch queueResult {
                    case .persisted, .alreadyDurable:
                        break
                    case .memoryOnly:
                        memoryOnly = true
                    case .rejected:
                        rejectedIds.insert(doc.id)
                    }
                }
                if !rejectedIds.isEmpty {
                    ledgerStore.settlements.removeAll { rejectedIds.contains($0.id) }
                    recomputeBalances(currentUid: userId)
                    errorMessage = "This couldn't be queued for sync. Try again when you're online."
                    return false
                }
                errorMessage = memoryOnly
                    ? "This is only kept in memory and will be lost if the app closes. Keep SpendWise open until you're online."
                    : nil
                return true
            }
            ledgerStore.settlements.removeAll { insertedIds.contains($0.id) }
            recomputeBalances(currentUid: userId)
            errorMessage = Self.userFacingMessage(from: error)
            // VISIBILITY: settle failure rate was invisible until someone
            // complained. Tag by scope + a coarse reason so the dashboard
            // can tell a permission wall from a transient network error.
            AnalyticsTracker.shared.track(.splitSettleFailed(
                scope: toWrite.contains { $0.groupId != nil } ? "group" : "friend",
                reason: Self.failureReasonTag(from: error)
            ))
            return false
        }
    }

    /// Coarse, PII-free bucket for a failed write — enough to triage on a
    /// dashboard without logging anyone's data.
    private static func failureReasonTag(from error: Error) -> String {
        let ns = error as NSError
        if ns.domain == "FIRFirestoreErrorDomain" {
            switch ns.code {
            case 7: return "permission_denied"
            case 5: return "not_found"
            case 8: return "resource_exhausted"
            case 4, 14: return "unavailable"
            default: return "firestore_\(ns.code)"
            }
        }
        return "other"
    }

    /// Suggested transfers that would zero out the current user's balances.
    public func suggestedSettlements(currentUid: String) -> [SuggestedTransfer] {
        // PAIRWISE, like Splitwise's default: you settle with exactly the
        // person you owe (or who owes you) — never rerouted through third
        // parties. Cross-person debt simplification is only safe when the
        // displayed balances are restructured with it (Splitwise's opt-in
        // "simplify group debts"); pairing greedy suggestions with pairwise
        // balances corrupts ledgers the moment someone records one.
        Self.pairwiseTransfers(balances: friendBalances, currentUid: currentUid)
    }

    /// One transfer per non-zero pairwise balance, in the owed direction.
    static func pairwiseTransfers(balances: [FriendBalance], currentUid: String) -> [SuggestedTransfer] {
        balances
            .filter { $0.netBalance != 0 }
            .sorted { abs($0.netBalance) > abs($1.netBalance) }
            .map { balance in
                balance.netBalance > 0
                    ? SuggestedTransfer(fromUid: balance.friendUid, toUid: currentUid, amount: balance.netBalance, currency: balance.currency)
                    : SuggestedTransfer(fromUid: currentUid, toUid: balance.friendUid, amount: -balance.netBalance, currency: balance.currency)
            }
    }

    private static func userFacingMessage(from error: Error) -> String {
        // Our own errors carry warm, written descriptions — use them.
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }
        // Everything else (Firestore/network) has technical text we never
        // want to surface ("FIRFirestoreErrorDomain error 7"). Map by kind to
        // something human; the real error is logged to CrashReporter separately.
        let ns = error as NSError
        switch ns.domain {
        case NSURLErrorDomain:
            return "You are offline — this will sync once you are back."
        case "FIRFirestoreErrorDomain":
            switch ns.code {
            case 7: return "You do not have permission to do that."
            case 8: return "You have hit a limit — give it a moment and try again."
            case 4, 14: return "Could not reach the server. It will retry on its own."
            default: return "Something did not go through. Give it another go."
            }
        default:
            return "Something did not go through. Give it another go."
        }
    }
}
