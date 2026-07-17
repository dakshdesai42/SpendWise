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
public protocol SplitRealtimeSubscription: Sendable {
    func cancel()
}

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
    func addSettlement(_ settlement: SplitSettlement) async throws
    /// Every settlement recorded inside one group — group payment history is
    /// visible to ALL members (Splitwise behavior), not just the two parties.
    func groupSettlements(groupId: String) async throws -> [SplitSettlement]
    /// Public profiles (name + photo) for arbitrary uids.
    func memberProfiles(uids: [String]) async throws -> [SplitMemberProfile]

    // Groups (`splitGroups` collection, memberUids array-contains queries)
    func groups(userId: String) async throws -> [SplitGroup]
    func createGroup(_ group: SplitGroup) async throws
    /// Persists roster/name/currency/emoji/budget changes for an existing group.
    func updateGroup(_ group: SplitGroup) async throws
    func deleteGroup(id: String) async throws
    /// Closes (archives) or reopens a group. Closed groups are read-only.
    func setGroupStatus(id: String, closed: Bool, actorUid: String) async throws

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
    /// Default keeps existing implementations (previews, tests) compiling;
    /// the production service overrides with a real Firestore write.
    func updateGroup(_ group: SplitGroup) async throws {}

    /// Default keeps existing implementations (previews, tests) compiling;
    /// the production service overrides with a real Firestore write.
    func updateSplitExpense(_ expense: SplitExpense) async throws {}

    /// Default keeps existing implementations (previews, tests) compiling;
    /// the production service overrides with a real groupId query.
    func groupSettlements(groupId: String) async throws -> [SplitSettlement] { [] }

    /// Public profiles (name + photo) for arbitrary uids — group members
    /// aren't necessarily friends. Default: none (monogram fallbacks).
    func memberProfiles(uids: [String]) async throws -> [SplitMemberProfile] { [] }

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
}
