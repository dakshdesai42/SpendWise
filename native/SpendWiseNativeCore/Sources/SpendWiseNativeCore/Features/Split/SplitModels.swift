import Foundation

// MARK: - Split Models
//
// Mirrors the web app's Firestore schema exactly (`splitExpenses`,
// `settlements`, `users/{uid}/friends`) so split data stays in sync across
// native and web. The model is friend-based à la Splitwise: every shared
// expense names its participants and per-person shares; balances are derived,
// never stored.

/// Lifecycle of a friend connection. Friendship requires consent: a request
/// stays `outgoing`/`incoming` until the receiving side accepts.
/// Edges written before this field existed (web app, early builds) decode as
/// `accepted` so existing friendships keep working.
public enum FriendStatus: String, Codable, Sendable {
    /// Mutual friends — can be added to groups and split expenses.
    case accepted
    /// They asked to be your friend; awaiting YOUR response.
    case incoming
    /// You asked to be their friend; awaiting THEIR response.
    case outgoing
}

/// A friend connection (stored bidirectionally under both users).
public struct SplitFriend: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let friendUid: String
    public var displayName: String
    public var email: String
    public var status: FriendStatus
    /// Profile photo, when the user has one. nil → monogram fallback.
    public var photoURL: String?

    public var id: String { friendUid }

    public init(
        friendUid: String,
        displayName: String,
        email: String,
        status: FriendStatus = .accepted,
        photoURL: String? = nil
    ) {
        self.friendUid = friendUid
        self.displayName = displayName
        self.email = email
        self.status = status
        self.photoURL = photoURL
    }

    // Custom decoding: legacy edges have no `status` → accepted.
    private enum CodingKeys: String, CodingKey {
        case friendUid, displayName, email, status, photoURL
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        friendUid = try container.decode(String.self, forKey: .friendUid)
        displayName = try container.decode(String.self, forKey: .displayName)
        email = try container.decode(String.self, forKey: .email)
        status = (try? container.decodeIfPresent(FriendStatus.self, forKey: .status)) ?? .accepted
        photoURL = try? container.decodeIfPresent(String.self, forKey: .photoURL)
    }
}

/// Minimal public profile of any SpendWise user — used to render group
/// members (who may not be your friends) with real names and photos.
public struct SplitMemberProfile: Identifiable, Equatable, Sendable {
    public let uid: String
    public var displayName: String
    public var photoURL: String?

    public var id: String { uid }

    public init(uid: String, displayName: String, photoURL: String? = nil) {
        self.uid = uid
        self.displayName = displayName
        self.photoURL = photoURL
    }
}

/// What a group is FOR. The kind drives which stats the group's Pulse
/// shows (a trip cares about per-day burn; a home cares about the monthly
/// cycle) and what the create sheet suggests. Optional and additive —
/// groups created before kinds existed behave as `.other`.
public enum SplitGroupKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case trip
    case home
    case couple
    case event
    case other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .trip: return "Trip"
        case .home: return "Home"
        case .couple: return "Couple"
        case .event: return "Event"
        case .other: return "Crew"
        }
    }

    /// SF Symbol for pickers and the group header chip.
    public var symbol: String {
        switch self {
        case .trip: return "airplane"
        case .home: return "house.fill"
        case .couple: return "heart.fill"
        case .event: return "balloon.2.fill"
        case .other: return "person.3.fill"
        }
    }

    /// Name-field placeholder that teaches by example.
    public var namePlaceholder: String {
        switch self {
        case .trip: return "e.g. Goa Trip, Euro Summer"
        case .home: return "e.g. Apartment 4B, Flat 12"
        case .couple: return "e.g. Us Two"
        case .event: return "e.g. Riya's Birthday, Diwali Party"
        case .other: return "e.g. Office Lunch Crew"
        }
    }
}

/// A named group (roommates, trip, team) with a fixed member roster.
/// Member display names are denormalized into the group doc so members who
/// aren't mutual friends still render with real names.
/// A cost the group KNOWS is coming but hasn't paid yet — the hotel
/// balance, the boat day. Planned costs turn the group's budget bar into
/// an operating picture: committed = paid + planned.
public struct GroupPlannedCost: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var amount: Decimal
    /// Optional payment deadline ("hotel balance due Jun 20").
    public var dueDate: Date?
    public var addedBy: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        amount: Decimal,
        dueDate: Date? = nil,
        addedBy: String
    ) {
        self.id = id
        self.name = name
        self.amount = amount
        self.dueDate = dueDate
        self.addedBy = addedBy
    }
}

public struct SplitGroup: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var memberUids: [String]
    /// UID → display name, written at creation/join time.
    public var memberNames: [String: String]
    public var createdBy: String
    public var createdAt: Date
    /// Default currency for the group's expenses and balances.
    /// nil on groups created before this existed — fall back to the
    /// viewer's own currency.
    public var currency: String?
    /// Optional emoji shown on the group's identity tile (alongside the
    /// hashed accent color). nil → color-only tile.
    public var coverEmoji: String?
    /// Optional user-uploaded cover photo URL for the group icon.
    public var coverPhotoURL: String?
    /// Optional spending budget for the group ("Goa trip: ₹50k").
    /// nil → no budget set.
    public var budget: Decimal?
    /// Raw kind string ("trip", "home", …). Stored raw so an older client
    /// never crashes decoding a kind it doesn't know yet.
    public var kindRawValue: String?
    /// "active" (default) or "closed". Closed groups are read-only archives
    /// with their receipts and memories intact.
    public var statusRawValue: String?
    public var closedAt: Date?
    public var closedBy: String?
    /// Trip/event window ("Jun 12–19"). Optional; the recap prefers these
    /// over created/closed timestamps when set.
    public var startDate: Date?
    public var endDate: Date?
    /// Known-but-unpaid costs. Members add/remove; logging one converts it
    /// into a real shared expense.
    public var plannedCosts: [GroupPlannedCost]?
    /// Splitwise-style debt simplification: when true, who-owes-who shows
    /// the FEWEST transfers that settle everyone (A→C directly instead of
    /// A→B→C) and settle actions target those pairs. Display + action stay
    /// consistent; the stored ledger remains raw pairwise history.
    public var simplifyDebts: Bool?

    public var isClosed: Bool { statusRawValue == "closed" }

    /// Typed kind; unknown/missing raw values read as `.other`.
    public var kind: SplitGroupKind {
        get { kindRawValue.flatMap(SplitGroupKind.init(rawValue:)) ?? .other }
        set { kindRawValue = newValue.rawValue }
    }

    public init(
        id: String,
        name: String,
        memberUids: [String],
        memberNames: [String: String],
        createdBy: String,
        createdAt: Date = Date(),
        currency: String? = nil,
        coverEmoji: String? = nil,
        coverPhotoURL: String? = nil,
        budget: Decimal? = nil,
        kindRawValue: String? = nil,
        statusRawValue: String? = nil,
        closedAt: Date? = nil,
        closedBy: String? = nil,
        startDate: Date? = nil,
        endDate: Date? = nil,
        plannedCosts: [GroupPlannedCost]? = nil,
        simplifyDebts: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.memberUids = memberUids
        self.memberNames = memberNames
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.currency = currency
        self.coverEmoji = coverEmoji
        self.coverPhotoURL = coverPhotoURL
        self.budget = budget
        self.kindRawValue = kindRawValue
        self.statusRawValue = statusRawValue
        self.closedAt = closedAt
        self.closedBy = closedBy
        self.startDate = startDate
        self.endDate = endDate
        self.plannedCosts = plannedCosts
        self.simplifyDebts = simplifyDebts
    }

    // Backward-compatible decode: groups written before these fields existed.
    private enum CodingKeys: String, CodingKey {
        case id, name, memberUids, memberNames, createdBy, createdAt, currency, coverEmoji, coverPhotoURL, budget
        case kindRawValue = "kind"
        case statusRawValue = "status"
        case closedAt, closedBy
        case startDate, endDate, plannedCosts, simplifyDebts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        memberUids = try c.decode([String].self, forKey: .memberUids)
        memberNames = try c.decode([String: String].self, forKey: .memberNames)
        createdBy = try c.decode(String.self, forKey: .createdBy)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        currency = try c.decodeIfPresent(String.self, forKey: .currency)
        coverEmoji = try c.decodeIfPresent(String.self, forKey: .coverEmoji)
        coverPhotoURL = try c.decodeIfPresent(String.self, forKey: .coverPhotoURL)
        budget = try c.decodeIfPresent(Decimal.self, forKey: .budget)
        kindRawValue = try c.decodeIfPresent(String.self, forKey: .kindRawValue)
        statusRawValue = try c.decodeIfPresent(String.self, forKey: .statusRawValue)
        closedAt = try c.decodeIfPresent(Date.self, forKey: .closedAt)
        closedBy = try c.decodeIfPresent(String.self, forKey: .closedBy)
        startDate = try c.decodeIfPresent(Date.self, forKey: .startDate)
        endDate = try c.decodeIfPresent(Date.self, forKey: .endDate)
        plannedCosts = try c.decodeIfPresent([GroupPlannedCost].self, forKey: .plannedCosts)
        simplifyDebts = try c.decodeIfPresent(Bool.self, forKey: .simplifyDebts)
    }
}

/// One shared expense: who paid, who participated, and each share.
///
/// Multicurrency rule: `amount`/`currency`/`splitAmounts` are the ORIGINAL,
/// stored forever for display ("I paid €40 for the taxi"). Balance math runs
/// in the ledger's settlement currency using a rate FROZEN at creation
/// (`fxRateToSettlement`), so historical debts never silently change when
/// today's exchange rate moves. We never store only the converted amount.
public struct SplitExpense: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: String
    public var description: String
    public var amount: Decimal
    public var currency: String
    /// UID of the member who fronted the money.
    public var paidBy: String
    /// All involved member UIDs (including the payer when they share cost).
    /// Who is on the bill. Normalised to one seat per person on every write —
    /// see `oneSeatPerPerson`. `didSet` covers later mutation; the
    /// initialisers cover construction (`didSet` does not fire during init).
    public var participants: [String] {
        didSet { participants = Self.oneSeatPerPerson(participants) }
    }
    /// UID → that person's share. Sums to `amount` for a valid expense.
    public var splitAmounts: [String: Decimal]
    /// Group this expense belongs to; nil = ad-hoc friend split.
    public var groupId: String?
    public var createdBy: String
    public var createdAt: Date
    /// Currency this expense's balance is tracked/settled in, snapshotted at
    /// creation (group's currency for group expenses; the expense's own
    /// currency for ad-hoc splits). nil on pre-multicurrency docs → falls back
    /// to `currency`.
    public var settlementCurrency: String?
    /// Frozen rate from `currency` → `settlementCurrency` at creation time.
    /// nil/≤0 → treated as 1 (no conversion). Never mutated in place; a
    /// correction is an explicit expense edit, not a silent rewrite.
    public var fxRateToSettlement: Decimal?
    /// Server revision for optimistic concurrency. Missing on legacy records
    /// and old offline queues, where it safely means revision zero.
    public var revision: Int?

    public init(
        id: String,
        description: String,
        amount: Decimal,
        currency: String,
        paidBy: String,
        participants: [String],
        splitAmounts: [String: Decimal],
        groupId: String? = nil,
        createdBy: String,
        createdAt: Date = Date(),
        settlementCurrency: String? = nil,
        fxRateToSettlement: Decimal? = nil,
        revision: Int? = nil
    ) {
        self.id = id
        self.description = description
        self.amount = amount
        self.currency = currency
        self.paidBy = paidBy
        self.participants = Self.oneSeatPerPerson(participants)
        self.splitAmounts = splitAmounts
        self.groupId = groupId
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.settlementCurrency = settlementCurrency
        self.fxRateToSettlement = fxRateToSettlement
        self.revision = revision
    }

    // MARK: - One seat per person
    //
    // `participants` is an ARRAY and `splitAmounts` is a MAP, so a repeated
    // uid survives in one and collapses in the other. Every balance surface
    // walks the array and charges the payer's side once PER ELEMENT while the
    // victim's side reads their share once from the map — so a bill over
    // [alice, bob, bob] left Alice's screen saying Bob owes 100 and Bob's
    // saying 50. Double-entry stops holding and two devices disagree about
    // real money.
    //
    // The guard used to live only in the Firestore decoder, which meant
    // documents READ FROM THE SERVER were safe while optimistic inserts and
    // offline-queued writes — both of which build this type directly — were
    // not. Normalising in the initialisers instead makes a `SplitExpense`
    // with a duplicated participant unrepresentable, so every consumer
    // (`SplitBalanceCalculator`, `GroupSummaryCalculator`, the activity row,
    // the settle planner) is correct without having to remember.
    //
    // Order is preserved: the remainder target for an equal split falls back
    // to the first participant when the payer is not on the bill, and that
    // has to stay deterministic across devices.
    static func oneSeatPerPerson(_ participants: [String]) -> [String] {
        var seen = Set<String>()
        return participants.filter { seen.insert($0).inserted }
    }

    // Backward-compatible decode: pre-multicurrency docs lack the snapshot.
    private enum CodingKeys: String, CodingKey {
        case id, description, amount, currency, paidBy, participants
        case splitAmounts, groupId, createdBy, createdAt
        case settlementCurrency, fxRateToSettlement, revision
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        description = try c.decode(String.self, forKey: .description)
        amount = try c.decode(Decimal.self, forKey: .amount)
        currency = try c.decode(String.self, forKey: .currency)
        paidBy = try c.decode(String.self, forKey: .paidBy)
        participants = Self.oneSeatPerPerson(try c.decode([String].self, forKey: .participants))
        splitAmounts = try c.decode([String: Decimal].self, forKey: .splitAmounts)
        groupId = try c.decodeIfPresent(String.self, forKey: .groupId)
        createdBy = try c.decode(String.self, forKey: .createdBy)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        settlementCurrency = try c.decodeIfPresent(String.self, forKey: .settlementCurrency)
        fxRateToSettlement = try c.decodeIfPresent(Decimal.self, forKey: .fxRateToSettlement)
        revision = try c.decodeIfPresent(Int.self, forKey: .revision)
    }

    public var resolvedRevision: Int { max(0, revision ?? 0) }

    /// Currency the balance lives in — snapshot when present, else the
    /// expense's own currency (legacy / same-currency expenses).
    public var resolvedSettlementCurrency: String {
        if let settlementCurrency, !settlementCurrency.isEmpty { return settlementCurrency }
        return currency
    }

    /// Frozen rate, clamped to a positive value (defaults to 1).
    public var resolvedRate: Decimal {
        if let fxRateToSettlement, fxRateToSettlement > 0 { return fxRateToSettlement }
        return 1
    }

    /// Total in the settlement currency (`amount` × frozen rate).
    public var settlementAmount: Decimal { amount * resolvedRate }

    /// One participant's share in the settlement currency.
    public func settlementShare(for uid: String) -> Decimal {
        (splitAmounts[uid] ?? 0) * resolvedRate
    }

    /// Equal split helper — distributes `amount` over `participants`, giving
    /// any rounding remainder to the payer so shares always sum exactly to
    /// the total.
    ///
    /// `currencyCode` is required, not defaulted: shares are rounded to the
    /// currency's smallest PAYABLE unit. Rounding to two places regardless of
    /// currency split a ¥100 bill into ¥33.33 shares — an amount that does not
    /// exist — and truncated the third decimal off every KWD, BHD and OMR
    /// share. A default here would just relocate that bug to whoever forgot
    /// the argument.
    public static func equalSplit(
        amount: Decimal,
        participants: [String],
        payer: String,
        currencyCode: String
    ) -> [String: Decimal] {
        // DEDUPE FIRST. Shares are stored in a dictionary, which collapses a
        // repeated uid, but the divisor and the remainder used to be computed
        // from the raw count — which included the duplicate. A 30.00 bill
        // over ["a", "a", "b"] allocated 10.00 each into two keys and then
        // computed the remainder against three, so the stored shares summed
        // to 20.00 and ten pounds fell out of the ledger.
        //
        // Order is preserved so the fallback remainder target (the first
        // participant, when the payer is not on the bill) stays deterministic.
        var seen = Set<String>()
        let uniqueParticipants = participants.filter { seen.insert($0).inserted }
        guard !uniqueParticipants.isEmpty else { return [:] }

        let count = Decimal(uniqueParticipants.count)
        var share = amount / count
        var rounded = Decimal()
        NSDecimalRound(
            &rounded, &share,
            SupportedCurrencies.minorUnitDigits(for: currencyCode),
            .down
        )

        var splits: [String: Decimal] = [:]
        for uid in uniqueParticipants {
            splits[uid] = rounded
        }
        let distributed = rounded * count
        let remainder = amount - distributed
        if remainder != 0 {
            let remainderTarget = uniqueParticipants.contains(payer) ? payer : uniqueParticipants[0]
            splits[remainderTarget, default: 0] += remainder
        }
        return splits
    }
}

/// A recorded repayment between two members. Like expenses, the `amount`/
/// `currency` are recorded as paid, and a frozen rate converts it into the
/// ledger's settlement currency for balance math.
public struct SplitSettlement: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var fromUid: String
    public var toUid: String
    public var amount: Decimal
    public var currency: String
    public var note: String?
    /// Settlement recorded inside a group; nil = ad-hoc friend settlement.
    public var groupId: String?
    public var createdBy: String
    public var createdAt: Date
    /// Settlement currency snapshot (see `SplitExpense`). nil → `currency`.
    public var settlementCurrency: String?
    /// Frozen rate `currency` → `settlementCurrency`. nil/≤0 → 1.
    public var fxRateToSettlement: Decimal?

    public init(
        id: String,
        fromUid: String,
        toUid: String,
        amount: Decimal,
        currency: String,
        note: String? = nil,
        groupId: String? = nil,
        createdBy: String,
        createdAt: Date = Date(),
        settlementCurrency: String? = nil,
        fxRateToSettlement: Decimal? = nil
    ) {
        self.id = id
        self.fromUid = fromUid
        self.toUid = toUid
        self.amount = amount
        self.currency = currency
        self.note = note
        self.groupId = groupId
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.settlementCurrency = settlementCurrency
        self.fxRateToSettlement = fxRateToSettlement
    }

    private enum CodingKeys: String, CodingKey {
        case id, fromUid, toUid, amount, currency, note, groupId, createdBy, createdAt
        case settlementCurrency, fxRateToSettlement
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        fromUid = try c.decode(String.self, forKey: .fromUid)
        toUid = try c.decode(String.self, forKey: .toUid)
        amount = try c.decode(Decimal.self, forKey: .amount)
        currency = try c.decode(String.self, forKey: .currency)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        groupId = try c.decodeIfPresent(String.self, forKey: .groupId)
        createdBy = try c.decode(String.self, forKey: .createdBy)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        settlementCurrency = try c.decodeIfPresent(String.self, forKey: .settlementCurrency)
        fxRateToSettlement = try c.decodeIfPresent(Decimal.self, forKey: .fxRateToSettlement)
    }

    public var resolvedSettlementCurrency: String {
        if let settlementCurrency, !settlementCurrency.isEmpty { return settlementCurrency }
        return currency
    }

    public var resolvedRate: Decimal {
        if let fxRateToSettlement, fxRateToSettlement > 0 { return fxRateToSettlement }
        return 1
    }

    /// Amount in the settlement currency (`amount` × frozen rate).
    public var settlementAmount: Decimal { amount * resolvedRate }
}

/// Derived: how a single friend stands relative to the current user, in ONE
/// currency. Positive `netBalance` = they owe you; negative = you owe them.
/// A friend with debts in several currencies produces one entry per currency
/// (Splitwise shows "$50" and "₹1,000" as separate lines, not a fake sum).
/// A ledger doc with a creation instant — the two fields the live-merge
/// contract needs (identity comes from `Identifiable`). Lets the merge be
/// one generic, tested function over both expenses and settlements.
public protocol SplitTimestamped {
    var createdAt: Date { get }
}

extension SplitExpense: SplitTimestamped {}
extension SplitSettlement: SplitTimestamped {}

public struct FriendBalance: Identifiable, Equatable, Sendable {
    public let friendUid: String
    public var displayName: String
    public var netBalance: Decimal
    /// Settlement currency of this balance. Empty = legacy/unknown → callers
    /// fall back to the screen's currency.
    public var currency: String

    /// Unique per (friend, currency) so multi-currency friends list cleanly.
    public var id: String { currency.isEmpty ? friendUid : "\(friendUid)#\(currency)" }

    public init(friendUid: String, displayName: String, netBalance: Decimal, currency: String = "") {
        self.friendUid = friendUid
        self.displayName = displayName
        self.netBalance = netBalance
        self.currency = currency
    }
}

// MARK: - SplitChangeEvent
//
// An immutable amendment slip: server-authored proof that money moved
// under the group's feet — an expense edited or deleted, a trip closed.
// Clients can only read these (rules enforce it), which is exactly what
// makes the timeline trustworthy.
public struct SplitChangeEvent: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case expenseEdited = "expense_edited"
        case expenseDeleted = "expense_deleted"
        case groupClosed = "group_closed"
        case groupReopened = "group_reopened"
    }

    public let id: String
    public let kind: Kind
    public let groupId: String?
    public let expenseId: String?
    public let actorUid: String
    public let title: String
    public let previousTitle: String?
    public let beforeAmount: Decimal?
    public let afterAmount: Decimal?
    public let currency: String
    /// uid → how much THAT person's share moved (+ owes more, − owes less).
    public let shareDeltas: [String: Decimal]
    public let participants: [String]
    public let createdAt: Date

    public init(
        id: String,
        kind: Kind,
        groupId: String?,
        expenseId: String?,
        actorUid: String,
        title: String,
        previousTitle: String? = nil,
        beforeAmount: Decimal?,
        afterAmount: Decimal?,
        currency: String,
        shareDeltas: [String: Decimal],
        participants: [String],
        createdAt: Date
    ) {
        self.id = id
        self.kind = kind
        self.groupId = groupId
        self.expenseId = expenseId
        self.actorUid = actorUid
        self.title = title
        self.previousTitle = previousTitle
        self.beforeAmount = beforeAmount
        self.afterAmount = afterAmount
        self.currency = currency
        self.shareDeltas = shareDeltas
        self.participants = participants
        self.createdAt = createdAt
    }
}
