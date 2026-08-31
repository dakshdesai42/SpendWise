import Foundation

@MainActor
public final class AppBootstrapper {
    private let stateStore: AppStateStore
    private let authService: AuthService
    /// The cached profile holds the signed-in account's display name, email
    /// and currency, so it goes in the same protected, backup-excluded store
    /// as the other read caches rather than in `UserDefaults`.
    private let snapshotStore: SnapshotStore
    private static let cacheKey = "spendwise.startup.cachedProfile"
    private static let profileCache = SnapshotCache<CachedProfile>(key: cacheKey)

    public private(set) var snapshot: StartupSnapshot?

    public init(
        stateStore: AppStateStore,
        authService: AuthService,
        expensesService: ExpensesService,
        recurringService: RecurringService,
        budgetService: BudgetService,
        goalsService: GoalsService,
        snapshotStore: SnapshotStore
    ) {
        self.stateStore = stateStore
        self.authService = authService
        self.snapshotStore = snapshotStore
    }

    public func bootstrap(month: String) async {
        stateStore.setPhase(.authLoading)

        do {
            // `currentUserId()` reads the already-restored session synchronously,
            // so this is fast.
            guard let userId = try await authService.currentUserId() else {
                snapshot = nil
                clearCachedProfile()
                // The bootstrapper's OWN store, not the process-global one —
                // which is the whole point of it being injected.
                DashboardSnapshotCache.clear(store: snapshotStore)
                SplitSnapshotCache.clear(store: snapshotStore)
                stateStore.setPhase(.authRequired)
                return
            }

            // Stale-while-revalidate: if we cached this same user's profile from
            // a previous launch, show the app IMMEDIATELY (no blocking profile
            // fetch), then refresh in the background. This is the launch-speed
            // win — the dashboard renders from cache while the network catches up.
            if let cached = cachedProfile(for: userId) {
                snapshot = makeSnapshot(userId: userId, profile: cached, month: month)
                stateStore.setPhase(.ready)
                refreshProfileInBackground(userId: userId, month: month)
                return
            }

            // First launch / different user: blocking load (no cache to show).
            stateStore.setPhase(.dataLoading)
            let loadedProfile = try await authService.loadProfile(userId: userId)
            persistProfile(loadedProfile, for: userId)
            snapshot = makeSnapshot(userId: userId, profile: loadedProfile, month: month)
            stateStore.setPhase(.ready)
        } catch {
            snapshot = nil
            stateStore.fail(Self.userFacingMessage(from: error))
        }
    }

    private func makeSnapshot(userId: String, profile: UserProfile, month: String) -> StartupSnapshot {
        StartupSnapshot(
            userId: userId,
            profile: profile,
            month: month,
            expensesCount: 0,
            recurringCount: 0,
            activeGoalsCount: 0,
            monthlyBudget: nil
        )
    }

    /// Refreshes the profile after a cache-hit launch — never blocks the UI and
    /// never downgrades the phase. On failure we keep showing the cached profile.
    private func refreshProfileInBackground(userId: String, month: String) {
        Task { [weak self] in
            guard let self else { return }
            guard let fresh = try? await self.authService.loadProfile(userId: userId) else { return }
            self.persistProfile(fresh, for: userId)
            // Only apply if we're still on the same user (no sign-out in between).
            if self.snapshot?.userId == userId {
                self.snapshot = self.makeSnapshot(userId: userId, profile: fresh, month: month)
            }
        }
    }

    // MARK: - Profile cache (App Group not needed; per-device launch cache)

    struct CachedProfile: Codable, Sendable {
        let userId: String
        let profile: UserProfile
    }

    private func cachedProfile(for userId: String) -> UserProfile? {
        Self.profileCache
            .load(from: snapshotStore) { $0.userId == userId }?
            .profile
    }

    private func persistProfile(_ profile: UserProfile, for userId: String) {
        Self.profileCache.save(
            CachedProfile(userId: userId, profile: profile),
            to: snapshotStore
        )
    }

    private func clearCachedProfile() {
        Self.profileCache.clear(snapshotStore)
    }

    /// Erase the launch profile cache without needing a bootstrapper instance.
    ///
    /// Sign-out happens far away from startup, but it is exactly when this
    /// cache must die: it holds the previous account's display name, email and
    /// currency, and it otherwise survives on disk until the next cold launch
    /// discovers there is no session.
    public static func clearCachedProfile(store: SnapshotStore) {
        profileCache.clear(store)
    }

    private static func userFacingMessage(from error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }

        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !fallback.isEmpty {
            return fallback
        }

        return "SpendWise could not open your account yet. Try again in a moment."
    }
}
