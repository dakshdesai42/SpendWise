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
    public private(set) var expenses: [SplitExpense] = []
    public private(set) var settlements: [SplitSettlement] = []
    /// Server-authored amendment slips (edits, deletions, closures).
    public private(set) var changeEvents: [SplitChangeEvent] = []
    public private(set) var groups: [SplitGroup] = []

    public private(set) var isLoading = false
    public private(set) var errorMessage: String?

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
    public private(set) var liveGroupId: String?
    public private(set) var groupLiveError: String?

    public init(service: SplitService, makeId: @escaping () -> String = { UUID().uuidString }) {
        self.service = service
        self.makeId = makeId
    }

    deinit {
        groupRealtimeSubscription?.cancel()
    }

    // MARK: - Loading

    public func load(userId: String) async {
        guard !userId.isEmpty else { return }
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
        if let value = try? await loadedExpenses { expenses = value } else { anyFailure = true }
        if let value = try? await loadedSettlements { settlements = value } else { anyFailure = true }
        if let value = try? await loadedGroups { groups = value } else { anyFailure = true }
        if let value = try? await loadedEvents { changeEvents = value }

        recomputeBalances(currentUid: userId)
        errorMessage = anyFailure
            ? "Some shared expenses couldn't load. Pull to refresh to try again."
            : nil
    }

    private func recomputeBalances(currentUid: String) {
        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: currentUid,
            expenses: expenses,
            settlements: settlements
        )
        var balances: [FriendBalance] = []
        var owed: [String: Decimal] = [:]
        var owe: [String: Decimal] = [:]
        for (currency, map) in byCurrency {
            for (uid, net) in map {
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

    /// Your net balance inside one group (positive = the group owes you).
    public func groupNet(_ group: SplitGroup, currentUid: String) -> Decimal {
        let net = groupBalanceMap(group, currentUid: currentUid)
        return net.values.reduce(0, +)
    }

    /// Per-member balances within a group, from your perspective. A group has
    /// a single settlement currency, so every slice carries `group.currency`.
    public func groupBalances(_ group: SplitGroup, currentUid: String) -> [FriendBalance] {
        let currency = group.currency ?? ""
        return groupBalanceMap(group, currentUid: currentUid)
            .map { uid, balance in
                FriendBalance(
                    friendUid: uid,
                    displayName: displayName(for: uid, currentUserId: currentUid),
                    netBalance: balance,
                    currency: currency
                )
            }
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

    public func groupActivity(_ group: SplitGroup) -> [GroupActivityItem] {
        let items = groupExpenses(group).map(GroupActivityItem.expense)
            + groupSettlements(group).map(GroupActivityItem.payment)
            + changeEvents.filter { $0.groupId == group.id }.map(GroupActivityItem.change)
        return items.sorted { $0.date > $1.date }
    }

    /// Everything that happened across ALL of Split — expenses and payments,
    /// group and non-group — as one stream for the main screen.
    public func activityFeed() -> [GroupActivityItem] {
        let items = expenses.map(GroupActivityItem.expense)
            + settlements.map(GroupActivityItem.payment)
        return items.sorted { $0.date > $1.date }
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

    /// Payments recorded inside this group, newest first — the group's
    /// history should show money moving, not just balances changing.
    public func groupSettlements(_ group: SplitGroup) -> [SplitSettlement] {
        settlements
            .filter { $0.groupId == group.id }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Pulls the group's full payment history (including payments between
    /// OTHER members, which the per-user load can't see) and merges it in.
    /// Call when a group detail opens.
    public func refreshGroupSettlements(userId: String, group: SplitGroup) async {
        guard let fetched = try? await service.groupSettlements(groupId: group.id),
              !fetched.isEmpty else { return }
        var byId = Dictionary(settlements.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for settlement in fetched {
            byId[settlement.id] = settlement
        }
        settlements = byId.values.sorted { $0.createdAt > $1.createdAt }
        recomputeBalances(currentUid: userId)
    }

    /// Keeps exactly one opened group live. The main Split tab remains
    /// pull-to-refresh; group detail gets the chat-like realtime behavior.
    public func startObservingGroup(userId: String, group: SplitGroup) {
        guard !userId.isEmpty else { return }
        guard liveGroupId != group.id else { return }

        stopObservingGroup()
        liveGroupId = group.id
        groupLiveError = nil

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
                    await MainActor.run {
                        guard self?.liveGroupId == group.id else { return }
                        self?.groupLiveError = message
                        self?.errorMessage = "Live group updates paused. Pull to refresh if something looks stale."
                    }
                }
            }
        ) else {
            liveGroupId = nil
            return
        }

        groupRealtimeSubscription = subscription
    }

    public func stopObservingGroup(groupId: String? = nil) {
        guard groupId == nil || liveGroupId == groupId else { return }
        groupRealtimeSubscription?.cancel()
        groupRealtimeSubscription = nil
        liveGroupId = nil
        groupLiveError = nil
    }

    private func applyGroupRealtimeSnapshot(
        _ snapshot: SplitGroupRealtimeSnapshot,
        groupId: String,
        userId: String
    ) {
        guard liveGroupId == groupId else { return }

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

        expenses.removeAll { $0.groupId == groupId }
        expenses.append(contentsOf: snapshot.expenses)
        expenses.sort { $0.createdAt > $1.createdAt }

        settlements.removeAll { $0.groupId == groupId }
        settlements.append(contentsOf: snapshot.settlements)
        settlements.sort { $0.createdAt > $1.createdAt }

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

    private func groupBalanceMap(_ group: SplitGroup, currentUid: String) -> [String: Decimal] {
        SplitBalanceCalculator.balances(
            currentUid: currentUid,
            expenses: expenses.filter { $0.groupId == group.id },
            settlements: settlements.filter { $0.groupId == group.id }
        )
    }

    @discardableResult
    public func createGroup(
        userId: String,
        name: String,
        memberUids: [String],
        currency: String? = nil,
        kind: SplitGroupKind? = nil
    ) async -> Bool {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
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

    /// True when nobody in the group owes anybody — every member's net is
    /// zero in every currency. The only state in which the group may be
    /// deleted (or a member removed): open debts can never be silently
    /// destroyed with the group.
    public func isGroupSettled(_ group: SplitGroup) -> Bool {
        group.memberUids.allSatisfy { !memberHasOpenBalance($0, in: group) }
    }

    @discardableResult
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
            errorMessage = "Group not found."
            return false
        }
        group.name = clean
        return await applyGroupUpdate(group)
    }

    /// Adds accepted friends who aren't already in the group.
    @discardableResult
    public func addMembers(groupId: String, memberUids newUids: [String]) async -> Bool {
        guard var group = groups.first(where: { $0.id == groupId }) else {
            errorMessage = "Group not found."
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
            errorMessage = "Group not found."
            return false
        }
        guard memberUid != group.createdBy else {
            errorMessage = "The group's creator can't be removed."
            return false
        }
        if memberHasOpenBalance(memberUid, in: group) {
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

    /// True if `memberUid` has any non-zero net (in any currency) within the
    /// group — computed from THEIR perspective, so debts to any member count.
    /// Whether one member still owes / is owed anything inside a group —
    /// the leave-group guard.
    public func memberHasOpenBalanceInGroup(_ memberUid: String, group: SplitGroup) -> Bool {
        memberHasOpenBalance(memberUid, in: group)
    }

    private func memberHasOpenBalance(_ memberUid: String, in group: SplitGroup) -> Bool {
        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: memberUid,
            expenses: expenses.filter { $0.groupId == group.id },
            settlements: settlements.filter { $0.groupId == group.id }
        )
        for (_, map) in byCurrency {
            for (_, net) in map where abs((net as NSDecimalNumber).doubleValue) >= 0.01 {
                return true
            }
        }
        return false
    }

    @discardableResult
    private func applyGroupUpdate(_ updated: SplitGroup) async -> Bool {
        do {
            try await service.updateGroup(updated)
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
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanDescription.isEmpty else {
            errorMessage = "Add a description."
            return false
        }
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return false
        }
        guard participants.count >= 2 else {
            errorMessage = "Pick at least one friend to split with."
            return false
        }

        let resolvedSplits = splits.isEmpty
            ? SplitExpense.equalSplit(amount: amount, participants: participants, payer: paidBy)
            : splits

        // Custom splits must add up.
        let total = resolvedSplits.values.reduce(Decimal(0), +)
        guard abs(((total - amount) as NSDecimalNumber).doubleValue) < 0.01 else {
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
            fxRateToSettlement: frozenRate
        )

        do {
            try await service.addSplitExpense(expense)
            expenses.insert(expense, at: 0)
            recomputeBalances(currentUid: userId)
            errorMessage = nil
            AnalyticsTracker.shared.track(.splitExpenseAdded(
                participantCount: participants.count,
                isGroup: groupId != nil,
                customSplit: !splits.isEmpty
            ))
            return true
        } catch {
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
            errorMessage = "That expense couldn't be found."
            return false
        }
        // Only the person who recorded a bill can rewrite it — same rule
        // the server enforces, said politely on-device.
        guard original.createdBy == userId else {
            errorMessage = "Only \(displayName(for: original.createdBy, currentUserId: userId)) can edit this bill."
            return false
        }

        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanDescription.isEmpty else {
            errorMessage = "Add a description."
            return false
        }
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return false
        }
        guard participants.count >= 2 else {
            errorMessage = "Pick at least one friend to split with."
            return false
        }

        let resolvedSplits = splits.isEmpty
            ? SplitExpense.equalSplit(amount: amount, participants: participants, payer: paidBy)
            : splits

        let total = resolvedSplits.values.reduce(Decimal(0), +)
        guard abs(((total - amount) as NSDecimalNumber).doubleValue) < 0.01 else {
            errorMessage = "Shares don't add up to the total."
            return false
        }

        let groupCurrency = groupId.flatMap { id in groups.first(where: { $0.id == id })?.currency }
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
            groupId: groupId,
            createdBy: original.createdBy,
            createdAt: original.createdAt,
            settlementCurrency: settlementCurrency,
            fxRateToSettlement: frozenRate
        )

        do {
            try await service.updateSplitExpense(updated)
            if let index = expenses.firstIndex(where: { $0.id == expenseId }) {
                expenses[index] = updated
            }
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
        do {
            try await service.deleteSplitExpense(id: expenseId)
            expenses.removeAll { $0.id == expenseId }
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

    /// Records that the current user paid a friend back (or vice versa).
    @discardableResult
    // MARK: - Settling (Splitwise semantics)
    //
    // A settlement is a payment between two people. Balances live in scopes:
    // each group is its own ledger, plus one non-group ledger. A payment
    // recorded from the friend level is ALLOCATED across the scopes that
    // carry the debt — otherwise the overall balance zeroes while a group
    // still shows "owes you", inviting a second settle that double-pays.

    /// Net with `friendUid` inside one scope (a group id, or nil = non-group)
    /// for a single settlement currency. Cross-currency nets are never mixed.
    private func scopedNet(with friendUid: String, currentUid: String, scope: String?, currency: String) -> Decimal {
        SplitBalanceCalculator.balancesByCurrency(
            currentUid: currentUid,
            expenses: expenses.filter { $0.groupId == scope },
            settlements: settlements.filter { $0.groupId == scope }
        )[currency]?[friendUid] ?? 0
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
        var slices: [BalanceSlice] = []
        for scope in scopes(with: friendUid) {
            let byCurrency = SplitBalanceCalculator.balancesByCurrency(
                currentUid: currentUid,
                expenses: expenses.filter { $0.groupId == scope },
                settlements: settlements.filter { $0.groupId == scope }
            )
            for (currency, map) in byCurrency {
                let net = map[friendUid] ?? 0
                if net != 0 {
                    slices.append(BalanceSlice(
                        groupId: scope,
                        groupName: groupName(for: scope),
                        net: net,
                        currency: currency
                    ))
                }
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
        includeAllScopes: Bool = true
    ) -> [BalanceExplanationLine] {
        let expenseLines = expenses.compactMap { expense -> BalanceExplanationLine? in
            guard (includeAllScopes || expense.groupId == scope),
                  expense.resolvedSettlementCurrency == currency else { return nil }

            let title = expense.description.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle = title.isEmpty ? "Shared expense" : title
            let ledgerName = groupName(for: expense.groupId) ?? "Personal"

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
                  settlement.resolvedSettlementCurrency == currency else { return nil }

            let amount = max(settlement.amount, 0) * settlement.resolvedRate
            guard amount > 0 else { return nil }
            let note = settlement.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = note.isEmpty ? "Settlement" : note
            let ledgerName = groupName(for: settlement.groupId) ?? "Personal"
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
            .filter { abs(($0.amount as NSDecimalNumber).doubleValue) >= 0.01 }
            .sorted { $0.date > $1.date }
    }

    /// Records a payment between you and a friend. The amount is capped at
    /// what's actually owed (paying "extra" can't flip the direction), and
    /// it's distributed across the group / non-group ledgers that carry the
    /// debt, largest first — so every screen agrees the moment it's recorded.
    @discardableResult
    public func settleWithFriend(
        userId: String,
        friendUid: String,
        amount requestedAmount: Decimal,
        currency: String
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
        // No cap: paying above the balance is normal life ("no change,
        // take 500"). The debt clears scope by scope; any surplus lands as
        // one friend-level settlement, flipping who owes whom.
        var remaining = max(requestedAmount, 0)
        guard remaining > 0 else {
            errorMessage = "Enter a valid amount."
            return false
        }

        let targets = positions
            .filter { theyPayYou ? $0.net > 0 : $0.net < 0 }
            .sorted { abs($0.net) > abs($1.net) }

        for target in targets {
            guard remaining > 0 else { break }
            let slice = min(remaining, abs(target.net))
            let recorded = await recordSettlement(
                userId: userId,
                fromUid: theyPayYou ? friendUid : userId,
                toUid: theyPayYou ? userId : friendUid,
                amount: slice,
                currency: targetCurrency,
                groupId: target.scope
            )
            guard recorded else { return false }
            remaining -= slice
        }

        // Overpayment: the extra is a real payment too — record it once at
        // friend level so the ledger flips instead of losing the change.
        if remaining > 0 {
            let recorded = await recordSettlement(
                userId: userId,
                fromUid: theyPayYou ? friendUid : userId,
                toUid: theyPayYou ? userId : friendUid,
                amount: remaining,
                currency: targetCurrency,
                groupId: nil
            )
            guard recorded else { return false }
        }
        return true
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

        Task { [service] in
            do {
                try await SyncStatusCenter.shared.track {
                    try await service.setGroupStatus(id: groupId, closed: true, actorUid: userId)
                }
            } catch {
                if let currentIndex = groups.firstIndex(where: { $0.id == groupId }) {
                    groups[currentIndex] = previous
                }
                errorMessage = "Couldn't close the group. Try again in a moment."
            }
        }
        return true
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

        Task { [service] in
            do {
                try await SyncStatusCenter.shared.track {
                    try await service.setGroupStatus(id: groupId, closed: false, actorUid: userId)
                }
            } catch {
                if let currentIndex = groups.firstIndex(where: { $0.id == groupId }) {
                    groups[currentIndex] = previous
                }
                errorMessage = "Couldn't reopen the group. Try again in a moment."
            }
        }
        return true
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
        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return false
        }
        let settlement = SplitSettlement(
            id: makeId(),
            fromUid: fromUid,
            toUid: toUid,
            amount: amount,
            currency: currency,
            note: note,
            groupId: groupId,
            createdBy: userId,
            // v1 settles in the balance's own currency, so the paid currency
            // IS the settlement currency (rate 1). The fields exist so a future
            // "pay in a different currency" flow can freeze its own rate.
            settlementCurrency: currency,
            fxRateToSettlement: 1
        )
        do {
            try await service.addSettlement(settlement)
            AnalyticsTracker.shared.track(.settlementCompleted(
                scope: groupId != nil ? "group" : "friend"
            ))
            settlements.insert(settlement, at: 0)
            recomputeBalances(currentUid: userId)
            errorMessage = nil
            return true
        } catch {
            errorMessage = Self.userFacingMessage(from: error)
            return false
        }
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
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }
        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "Something went wrong. Try again." : fallback
    }
}
