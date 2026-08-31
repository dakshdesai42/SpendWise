import Foundation
import Observation

@MainActor
@Observable
public final class SavingsGoalViewModel {
    public private(set) var goals: [SavingsGoal] = []
    public private(set) var isLoading = false
    public private(set) var isMutating = false
    public private(set) var errorMessage: String?
    public private(set) var hasLoadedOnce = false
    public private(set) var lastUpdatedAt: Date?

    private let goalsService: any GoalsDataService
    private var lastUserId: String = ""

    public init(goalsService: any GoalsDataService) {
        self.goalsService = goalsService
    }

    public func load(userId: String) async {
        lastUserId = userId
        isLoading = true
        defer {
            isLoading = false
            hasLoadedOnce = true
        }
        errorMessage = nil

        do {
            goals = try await goalsService.loadGoals(userId: userId)
                .sorted { $0.createdAt > $1.createdAt }
            lastUpdatedAt = Date()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func ensureLoaded(userId: String) async {
        guard !(isLoading && lastUserId == userId) else { return }
        guard !hasLoadedOnce || lastUserId != userId else { return }
        await load(userId: userId)
    }

    public func addGoal(userId: String, name: String, targetAmount: Decimal, deadline: Date?, icon: String) async -> Bool {
        guard !isMutating else { return false }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = Strings.Goals.nameRequired
            return false
        }
        guard trimmedName.count <= 100 else {
            errorMessage = Strings.Goals.nameTooLong
            return false
        }
        guard targetAmount > .zero else {
            errorMessage = Strings.Goals.targetMustBePositive
            return false
        }
        guard targetAmount <= 999_999_999 else {
            errorMessage = Strings.Goals.targetTooLarge
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        let goal = SavingsGoal(
            userId: userId,
            name: name,
            targetAmount: targetAmount,
            deadline: deadline,
            icon: icon
        )

        // SYNC HONESTY: land it now, confirm behind the shared strip,
        // roll back with an explanation if the network says no.
        goals.insert(goal, at: 0)
        lastUpdatedAt = Date()
        AnalyticsTracker.shared.track(.goalCreated)

        // AWAITED, NOT DETACHED. The optimistic change above is what
        // makes the UI feel instant; this is what makes the RESULT
        // honest. Firing the write into an unawaited Task and
        // returning true unconditionally meant callers — which read
        // this Bool as "saved" — played a success haptic and
        // dismissed, and the rollback then happened silently behind
        // a screen the user had already left.
        do {
            try await SyncStatusCenter.shared.track {
                try await goalsService.addGoal(goal)
            }
            return true
        } catch {
            goals.removeAll { $0.id == goal.id }
            errorMessage = Self.writeFailureMessage(for: error)
            return false
        }
    }

    public func addSavings(userId: String, goalId: String, amount: Decimal) async -> Bool {
        guard !isMutating else { return false }
        guard amount > .zero else {
            errorMessage = Strings.Goals.contributionMustBePositive
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        guard let index = goals.firstIndex(where: { $0.id == goalId }) else {
            // Goal not in local array — reload, then let the caller retry.
            await load(userId: userId)
            if !goals.contains(where: { $0.id == goalId }) {
                errorMessage = "That goal isn't available right now. Try again in a moment."
            }
            return false
        }

        goals[index].currentSaved += amount
        lastUpdatedAt = Date()
        AnalyticsTracker.shared.track(.goalContribution(goalId: goalId))

        // AWAITED, NOT DETACHED. The optimistic change above is what
        // makes the UI feel instant; this is what makes the RESULT
        // honest. Firing the write into an unawaited Task and
        // returning true unconditionally meant callers — which read
        // this Bool as "saved" — played a success haptic and
        // dismissed, and the rollback then happened silently behind
        // a screen the user had already left.
        do {
            try await SyncStatusCenter.shared.track {
                try await goalsService.addSavings(userId: userId, goalId: goalId, amount: amount)
            }
            return true
        } catch {
            if let currentIndex = goals.firstIndex(where: { $0.id == goalId }) {
                goals[currentIndex].currentSaved -= amount
            }
            errorMessage = Self.writeFailureMessage(for: error)
            return false
        }
    }

    public func updateGoal(goalId: String, name: String, targetAmount: Decimal, deadline: Date?, icon: String) async -> Bool {
        guard !isMutating else { return false }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = Strings.Goals.nameRequired
            return false
        }
        guard trimmedName.count <= 100 else {
            errorMessage = Strings.Goals.nameTooLong
            return false
        }
        guard targetAmount > .zero else {
            errorMessage = Strings.Goals.targetMustBePositive
            return false
        }
        guard targetAmount <= 999_999_999 else {
            errorMessage = Strings.Goals.targetTooLarge
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        guard let index = goals.firstIndex(where: { $0.id == goalId }) else { return false }
        var updated = goals[index]
        updated.name = name
        updated.targetAmount = targetAmount
        updated.deadline = deadline
        updated.icon = icon

        let previous = goals[index]
        goals[index] = updated
        lastUpdatedAt = Date()

        // AWAITED, NOT DETACHED. The optimistic change above is what
        // makes the UI feel instant; this is what makes the RESULT
        // honest. Firing the write into an unawaited Task and
        // returning true unconditionally meant callers — which read
        // this Bool as "saved" — played a success haptic and
        // dismissed, and the rollback then happened silently behind
        // a screen the user had already left.
        do {
            try await SyncStatusCenter.shared.track {
                try await goalsService.updateGoal(updated)
            }
            return true
        } catch {
            if let currentIndex = goals.firstIndex(where: { $0.id == goalId }) {
                goals[currentIndex] = previous
            }
            errorMessage = Self.writeFailureMessage(for: error)
            return false
        }
    }

    public func deleteGoal(userId: String, goalId: String) async -> Bool {
        guard !isMutating else { return false }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        guard let index = goals.firstIndex(where: { $0.id == goalId }) else { return false }
        let removed = goals[index]

        goals.remove(at: index)
        lastUpdatedAt = Date()
        AnalyticsTracker.shared.track(.goalDeleted(goalId: goalId))

        // AWAITED, NOT DETACHED. The optimistic change above is what
        // makes the UI feel instant; this is what makes the RESULT
        // honest. Firing the write into an unawaited Task and
        // returning true unconditionally meant callers — which read
        // this Bool as "saved" — played a success haptic and
        // dismissed, and the rollback then happened silently behind
        // a screen the user had already left.
        do {
            try await SyncStatusCenter.shared.track {
                try await goalsService.deleteGoal(userId: userId, goalId: goalId)
            }
            return true
        } catch {
            let insertAt = min(index, goals.count)
            goals.insert(removed, at: insertAt)
            errorMessage = Self.writeFailureMessage(for: error)
            return false
        }
    }

    /// What to tell the user when a write did not land.
    ///
    /// A connectivity failure and a server rejection are different problems
    /// and deserve different words; `BackendFailureClassifier` already knows
    /// which is which, from status codes rather than localized text.
    static func writeFailureMessage(for error: Error) -> String {
        switch BackendFailureClassifier.classify(error) {
        case .transient:
            return "Couldn't reach the server. Check your connection and try again."
        case .permanent:
            return error.localizedDescription
        }
    }
}
