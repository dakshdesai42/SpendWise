import Foundation

@MainActor
public final class AppBootstrapper {
    private let stateStore: AppStateStore
    private let authService: AuthService
    private let userDefaults: UserDefaults
    private let cacheKey = "spendwise.startup.cachedProfile"

    public private(set) var snapshot: StartupSnapshot?

    public init(
        stateStore: AppStateStore,
        authService: AuthService,
        expensesService: ExpensesService,
        recurringService: RecurringService,
        budgetService: BudgetService,
        goalsService: GoalsService,
        userDefaults: UserDefaults = .standard
    ) {
        self.stateStore = stateStore
        self.authService = authService
        self.userDefaults = userDefaults
    }

    public func bootstrap(month: String) async {
        stateStore.setPhase(.authLoading)

        do {
            // `currentUserId()` reads the already-restored session synchronously,
            // so this is fast.
            guard let userId = try await authService.currentUserId() else {
                snapshot = nil
                clearCachedProfile()
                DashboardSnapshotCache.clear()
                SplitSnapshotCache.clear()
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

    private struct CachedProfile: Codable {
        let userId: String
        let profile: UserProfile
    }

    private func cachedProfile(for userId: String) -> UserProfile? {
        guard let data = userDefaults.data(forKey: cacheKey),
              let cached = try? JSONDecoder().decode(CachedProfile.self, from: data),
              cached.userId == userId else {
            return nil
        }
        return cached.profile
    }

    private func persistProfile(_ profile: UserProfile, for userId: String) {
        if let data = try? JSONEncoder().encode(CachedProfile(userId: userId, profile: profile)) {
            userDefaults.set(data, forKey: cacheKey)
        }
    }

    private func clearCachedProfile() {
        userDefaults.removeObject(forKey: cacheKey)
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
