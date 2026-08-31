import Foundation
import Observation

// MARK: - Personal cashflow memory
//
// The app learns the SHAPE of your month: when money arrives (payday),
// what's already spoken for (bills live in the recurring engine; one-off
// expected payments and irregular income live here), and what your goals
// quietly reserve. Together they answer the question a monthly budget
// can't: "after everything I already know about, what can I spend — and
// until when?"
//
// This knowledge belongs to the ACCOUNT, not the device: it is keyed by
// the signed-in user (two people sharing a phone never see each other's
// paydays) and synced through the cloud so it follows the user to a new
// device. Local cache answers instantly at launch; the cloud copy wins
// when it's newer.

/// A one-off future payment or income the user KNOWS is coming but hasn't
/// happened yet ("car service ₹3,000 on the 15th", "freelance ₹8,000 on
/// the 20th"). Cleared automatically once the date passes.
public struct ExpectedCashflowItem: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var name: String
    public var amount: Decimal
    public var date: Date
    /// true = money coming in; false = money going out.
    public var isIncome: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        amount: Decimal,
        date: Date,
        isIncome: Bool
    ) {
        self.id = id
        self.name = name
        self.amount = amount
        self.date = date
        self.isIncome = isIncome
    }
}

/// One way money arrives: a salary on the 1st, freelance every Friday.
/// The amount is optional — a stream can shape the horizon ("until
/// Freelance pays") even when its size varies too much to predict.
public struct IncomeStream: Identifiable, Equatable, Codable, Sendable {
    public enum Cadence: Equatable, Codable, Sendable {
        /// Day of month (1–31, clamped to short months).
        case monthly(day: Int)
        /// Weekday, 1 = Sunday … 7 = Saturday (Calendar convention).
        case weekly(weekday: Int)
    }

    public var id: String
    public var name: String
    public var amount: Decimal?
    public var cadence: Cadence

    public init(
        id: String = UUID().uuidString,
        name: String,
        amount: Decimal? = nil,
        cadence: Cadence
    ) {
        self.id = id
        self.name = name
        self.amount = amount
        self.cadence = cadence
    }
}

public struct CashflowProfile: Equatable, Codable, Sendable {
    /// Day of month money arrives (1–31; clamped to short months). nil =
    /// no payday set — the horizon falls back to month end.
    public var paydayDay: Int?
    public var expectedItems: [ExpectedCashflowItem]
    /// v2: several ways money arrives. Optional so v1 blobs decode; the
    /// store materializes it from `paydayDay` on first load.
    public var incomeStreams: [IncomeStream]?
    /// Last user edit — lets two copies of the profile (this device vs the
    /// cloud) agree on which one is the truth. Optional so profiles saved
    /// by older builds still decode.
    public var updatedAt: Date?

    public init(
        paydayDay: Int? = nil,
        expectedItems: [ExpectedCashflowItem] = [],
        incomeStreams: [IncomeStream]? = nil,
        updatedAt: Date? = nil
    ) {
        self.paydayDay = paydayDay
        self.expectedItems = expectedItems
        self.incomeStreams = incomeStreams
        self.updatedAt = updatedAt
    }

    /// The streams the calculators reason over: explicit v2 streams, or the
    /// legacy single payday dressed as one.
    public var effectiveIncomeStreams: [IncomeStream] {
        if let incomeStreams { return incomeStreams }
        if let paydayDay {
            return [IncomeStream(id: "legacy-payday", name: "Payday", cadence: .monthly(day: paydayDay))]
        }
        return []
    }

    /// The single day the Budget prediction engine anchors on: the first
    /// monthly stream (or the legacy payday).
    public var primaryPaydayDay: Int? {
        for stream in effectiveIncomeStreams {
            if case .monthly(let day) = stream.cadence { return day }
        }
        return paydayDay
    }

    public var isConfigured: Bool {
        !effectiveIncomeStreams.isEmpty || !expectedItems.isEmpty
    }
}

/// Backend hook for syncing the profile. The host app provides a
/// Firestore-backed implementation; previews and tests run without one
/// (the store then behaves local-only).
public protocol CashflowSyncService: Sendable {
    func load(userId: String) async throws -> CashflowProfile?
    func save(_ profile: CashflowProfile, userId: String) async throws
}

/// Account-scoped storage with a local-first read path: the signed-in
/// user's cashflow shape is available instantly at launch from the local
/// cache, then reconciled with the cloud copy (newest edit wins).
@MainActor
@Observable
public final class CashflowMemoryStore {
    public static let shared = CashflowMemoryStore()

    /// Pre-account storage key — one shared blob for the whole device.
    /// Migrated into the first account that signs in, then removed.
    private static let legacyKey = "spendwise.cashflow.profile"

    private let defaults: UserDefaults
    public private(set) var profile: CashflowProfile
    private var userId: String?
    private var syncService: (any CashflowSyncService)?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Empty until an account is attached — never show one user's
        // paydays to another.
        profile = CashflowProfile()
    }

    private var storageKey: String? {
        userId.map { "spendwise.cashflow.profile.\($0)" }
    }

    /// Attaches the store to the signed-in account (nil on sign-out).
    /// Loads the account's local cache immediately, migrates any legacy
    /// device-wide profile into it, then reconciles with the cloud.
    public func configure(userId: String?, syncService: (any CashflowSyncService)? = nil) async {
        if let syncService {
            self.syncService = syncService
        }

        guard self.userId != userId else { return }
        self.userId = userId

        guard userId != nil, let key = storageKey else {
            profile = CashflowProfile()
            return
        }

        // 1. This account's local cache, instantly.
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(CashflowProfile.self, from: data) {
            profile = decoded
        } else if let legacyData = defaults.data(forKey: Self.legacyKey),
                  let decoded = try? JSONDecoder().decode(CashflowProfile.self, from: legacyData) {
            // One-time adoption: the old device-wide profile belongs to
            // whoever is signed in when this build first runs.
            profile = decoded
            defaults.set(legacyData, forKey: key)
            defaults.removeObject(forKey: Self.legacyKey)
        } else {
            profile = CashflowProfile()
        }
        migrateLegacyPaydayIfNeeded()
        prunePastItems()

        // 2. Reconcile with the cloud — the newer edit wins, and whichever
        // side was stale gets refreshed.
        await reconcileWithRemote()
    }

    public func update(_ mutate: (inout CashflowProfile) -> Void) {
        var next = profile
        mutate(&next)
        next.updatedAt = Date()
        profile = next
        persistLocal()
        pushRemote()
    }

    /// Expected items whose date has passed have either happened (and been
    /// logged as real entries) or won't — either way they stop haunting
    /// the forecast. Pruning is hygiene, not an edit: it doesn't bump
    /// `updatedAt`, so it can never out-vote a real change from another
    /// device.
    public func prunePastItems(now: Date = Date()) {
        let startOfToday = Calendar.current.startOfDay(for: now)
        guard profile.expectedItems.contains(where: { $0.date < startOfToday }) else { return }
        profile.expectedItems.removeAll { $0.date < startOfToday }
        persistLocal()
    }

    /// v1 stored one payday; v2 stores streams. Materialize once so editors
    /// always work with streams. Not an "edit" — no updatedAt bump.
    private func migrateLegacyPaydayIfNeeded() {
        guard profile.incomeStreams == nil else { return }
        if let paydayDay = profile.paydayDay {
            profile.incomeStreams = [
                IncomeStream(id: "legacy-payday", name: "Payday", cadence: .monthly(day: paydayDay))
            ]
        } else {
            profile.incomeStreams = []
        }
        persistLocal()
    }

    // MARK: - Sync

    private func reconcileWithRemote() async {
        guard let userId, let syncService else { return }
        let localProfile = profile

        guard let remote = try? await syncService.load(userId: userId) else {
            // No cloud copy yet — seed it from local so a second device
            // has something to pull.
            if localProfile.isConfigured {
                pushRemote()
            }
            return
        }

        // Only apply if the account didn't change while we were fetching.
        guard self.userId == userId else { return }

        let localStamp = localProfile.updatedAt ?? .distantPast
        let remoteStamp = remote.updatedAt ?? .distantPast
        if remoteStamp > localStamp {
            profile = remote
            prunePastItems()
        } else if localStamp > remoteStamp, localProfile.isConfigured {
            pushRemote()
        }
    }

    private func persistLocal() {
        guard let key = storageKey else { return }
        if let data = try? JSONEncoder().encode(profile) {
            defaults.set(data, forKey: key)
        }
    }

    /// SYNC HONESTY: the edit already landed locally; the upload confirms
    /// behind the quiet strip and simply retries on next edit if it fails.
    private func pushRemote() {
        guard let userId, let syncService else { return }
        let snapshot = profile
        Task {
            try? await SyncStatusCenter.shared.track {
                try await syncService.save(snapshot, userId: userId)
            }
        }
    }
}
