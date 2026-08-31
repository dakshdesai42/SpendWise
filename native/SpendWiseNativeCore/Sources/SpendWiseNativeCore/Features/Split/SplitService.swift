import Foundation

// MARK: - SplitService
//
// Abstraction over the shared-expense backend. The Firebase implementation
// (host app) reads/writes the same collections as the web app:
//   - `splitExpenses`            (participants array-contains queries)
//   - `settlements`              (fromUid / toUid queries)
//   - `users/{uid}/friends`      (bidirectional friend docs)

/// Cancellable live backend subscription. Core owns only this tiny abstraction;
/// Firebase's concrete ListenerRegistration stays in the host app target.
///
/// Refines the app-wide `LiveSubscription` (see `Services/LiveQuery.swift`)
/// and adds nothing to it — the two were the same idea under different names
/// once personal expenses gained a live feed of their own. Existing
/// conformers satisfy it unchanged.
public protocol SplitRealtimeSubscription: LiveSubscription {}

public struct SplitGroupRealtimeSnapshot: Equatable, Sendable {
    /// nil means the group document disappeared or is no longer readable.
    public var group: SplitGroup?
    /// Group expenses visible to the current user. Firestore rules currently
    /// scope split expense reads to participants.
    public var expenses: [SplitExpense]
    /// Group settlements are visible to all members.
    public var settlements: [SplitSettlement]

    public init(
        group: SplitGroup?,
        expenses: [SplitExpense],
        settlements: [SplitSettlement]
    ) {
        self.group = group
        self.expenses = expenses
        self.settlements = settlements
    }
}

/// One domain's fresh server truth from the per-user live feed. Each case
/// carries the COMPLETE current result of that domain's live query — the
/// consumer diffs against what that query previously delivered, so doc
/// deletions propagate and docs from other sources (whole-room group pulls,
/// parked offline writes) survive.
public enum SplitUserRealtimeUpdate: Sendable {
    case friends([SplitFriend])
    case expenses([SplitExpense])
    case settlements([SplitSettlement])
    case groups([SplitGroup])
    case changeEvents([SplitChangeEvent])
}

public protocol SplitService: Sendable {
    // Friends — consent-based. A request writes BOTH edges (`outgoing` on
    // the sender, `incoming` on the receiver); only an accept from the
    // receiver upgrades both to `accepted`.
    func friends(userId: String) async throws -> [SplitFriend]
    /// Sends a friend request by email. Implementations resolve the email to
    /// a uid. Returns the pending friend (status `.outgoing`).
    func sendFriendRequest(userId: String, email: String) async throws -> SplitFriend
    /// Sends a friend request by uid (from search results).
    func sendFriendRequest(userId: String, friendUid: String) async throws -> SplitFriend
    /// Accepts (`accept: true` — both edges become `accepted`) or declines
    /// (`accept: false` — both edges are deleted) an incoming request.
    func respondToFriendRequest(userId: String, friendUid: String, accept: Bool) async throws
    func removeFriend(userId: String, friendUid: String) async throws

    /// Finds SpendWise users by display-name or email prefix (min 2 chars).
    /// Excludes the searching user. Capped small — this is people-finding,
    /// not a directory browse.
    func searchUsers(matching query: String, excluding userId: String) async throws -> [SplitFriend]

    // Shared expenses
    func splitExpenses(userId: String) async throws -> [SplitExpense]
    func addSplitExpense(_ expense: SplitExpense) async throws
    /// Persists amount/description/payer/participant/split changes for an
    /// existing split expense. `id` identifies which document to overwrite.
    func updateSplitExpense(_ expense: SplitExpense) async throws
    func deleteSplitExpense(id: String) async throws

    // Change receipts — server-authored amendment history.
    func changeEvents(userId: String) async throws -> [SplitChangeEvent]

    // Settlements
    func settlements(userId: String) async throws -> [SplitSettlement]
    /// Deletes a recorded payment (creator-only, enforced by rules).
    func deleteSettlement(id: String) async throws
    func addSettlement(_ settlement: SplitSettlement) async throws
    /// Records several settlements as ONE atomic write (all-or-nothing).
    /// A friend-level settle spans multiple ledgers; landing half of it
    /// leaves every screen lying about who owes whom. The default loops
    /// (in-memory stores are trivially atomic); Firestore overrides with
    /// a single batched commit.
    func addSettlements(_ settlements: [SplitSettlement]) async throws
    /// Every settlement recorded inside one group — group payment history is
    /// visible to ALL members (Splitwise behavior), not just the two parties.
    func groupSettlements(groupId: String) async throws -> [SplitSettlement]
    /// The group's complete bill history — including bills the current user
    /// isn't on. Group surfaces must compute from the WHOLE room.
    func groupExpenses(groupId: String) async throws -> [SplitExpense]
    /// Public profiles (name + photo) for arbitrary uids.
    func memberProfiles(uids: [String]) async throws -> [SplitMemberProfile]

    // Groups (`splitGroups` collection, memberUids array-contains queries)
    func groups(userId: String) async throws -> [SplitGroup]
    func createGroup(_ group: SplitGroup) async throws
    /// Persists roster/name/currency/emoji/budget changes for an existing group.
    func updateGroup(_ group: SplitGroup, rosterChanged: Bool) async throws
    func deleteGroup(id: String) async throws
    /// Closes (archives) or reopens a group. Closed groups are read-only.
    func setGroupStatus(id: String, closed: Bool, actorUid: String) async throws
    /// Per-group notification mute, stored on the user's own doc; the
    /// server checks it before sending group pushes.
    func mutedGroupIds(userId: String) async throws -> [String]
    func setGroupMuted(userId: String, groupId: String, muted: Bool) async throws
    /// One-shot history import (Splitwise migration): writes the group and
    /// its full past in batches, PRESERVING historical dates.
    func importSplitHistory(
        group: SplitGroup,
        expenses: [SplitExpense],
        settlements: [SplitSettlement]
    ) async throws

    /// Live feed for EVERYTHING this user is on: their expenses,
    /// settlements, groups, friend edges, and amendment history. Powers the
    /// whole Split tab staying current without pull-to-refresh — including
    /// writes from other members and the same account on another device.
    /// One subscription per signed-in user; cancel on sign-out.
    func observeUserSplitData(
        userId: String,
        onUpdate: @escaping (SplitUserRealtimeUpdate) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription?

    /// Live feed for the currently opened group. Implementations should keep
    /// this scoped to one group/screen and cancel immediately on dismiss.
    func observeGroupActivity(
        userId: String,
        groupId: String,
        onUpdate: @escaping (SplitGroupRealtimeSnapshot) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription?
}

public extension SplitService {
    func deleteSettlement(id: String) async throws {
        throw NSError(
            domain: "SplitService", code: -1,
            userInfo: [NSLocalizedDescriptionKey: "Deleting payments isn't supported here."]
        )
    }

    /// Default keeps existing implementations (previews, tests) compiling;
    /// the production service overrides with a real Firestore write.
    func updateGroup(_ group: SplitGroup, rosterChanged: Bool) async throws {}
    // Back-compat convenience: default to the safe (full) path.
    func updateGroup(_ group: SplitGroup) async throws {
        try await updateGroup(group, rosterChanged: true)
    }

    /// Default keeps existing implementations (previews, tests) compiling;
    /// the production service overrides with a real Firestore write.
    func updateSplitExpense(_ expense: SplitExpense) async throws {}

    /// Default keeps existing implementations (previews, tests) compiling.
    /// In-memory stores apply writes synchronously, so the loop is already
    /// all-or-nothing in practice; the Firestore service overrides this
    /// with one batched commit for true atomicity.
    func addSettlements(_ settlements: [SplitSettlement]) async throws {
        for settlement in settlements { try await addSettlement(settlement) }
    }

    /// Default keeps existing implementations (previews, tests) compiling;
    /// the production service overrides with a real groupId query.
    func groupSettlements(groupId: String) async throws -> [SplitSettlement] { [] }
    func groupExpenses(groupId: String) async throws -> [SplitExpense] { [] }

    /// Public profiles (name + photo) for arbitrary uids — group members
    /// aren't necessarily friends. Default: none (monogram fallbacks).
    func memberProfiles(uids: [String]) async throws -> [SplitMemberProfile] { [] }

    /// Default keeps previews/tests/simple services pull-to-refresh based.
    func observeUserSplitData(
        userId: String,
        onUpdate: @escaping (SplitUserRealtimeUpdate) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription? { nil }

    /// Default keeps previews/tests/simple services pull-to-refresh based.
    func observeGroupActivity(
        userId: String,
        groupId: String,
        onUpdate: @escaping (SplitGroupRealtimeSnapshot) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription? { nil }
}

public extension SplitService {
    /// Default: no history. The Firestore service overrides this with the
    /// splitEvents query; in-memory stores simply have no amendments.
    func changeEvents(userId: String) async throws -> [SplitChangeEvent] { [] }

    /// Default no-op for in-memory stores.
    func setGroupStatus(id: String, closed: Bool, actorUid: String) async throws {}

    /// Defaults: nothing muted, mute writes ignored (previews/tests).
    func mutedGroupIds(userId: String) async throws -> [String] { [] }
    func setGroupMuted(userId: String, groupId: String, muted: Bool) async throws {}

    /// Default: sequential writes (tests/previews). Firebase overrides with
    /// batched writes that keep historical timestamps.
    func importSplitHistory(
        group: SplitGroup,
        expenses: [SplitExpense],
        settlements: [SplitSettlement]
    ) async throws {
        try await createGroup(group)
        for expense in expenses { try await addSplitExpense(expense) }
        for settlement in settlements { try await addSettlement(settlement) }
    }
}
