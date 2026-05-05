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

        do {
            try await goalsService.addGoal(goal)
            AnalyticsTracker.shared.track(.goalCreated(name: name, targetAmount: targetAmount))
            goals.insert(goal, at: 0)
            lastUpdatedAt = Date()
            return true
        } catch {
            errorMessage = error.localizedDescription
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

        do {
            try await goalsService.addSavings(userId: userId, goalId: goalId, amount: amount)
            AnalyticsTracker.shared.track(.goalContribution(goalId: goalId, amount: amount))
            if let index = goals.firstIndex(where: { $0.id == goalId }) {
                goals[index].currentSaved += amount
            } else {
                // Goal not in local array — reload to stay in sync.
                await load(userId: userId)
            }
            lastUpdatedAt = Date()
            return true
        } catch {
            errorMessage = error.localizedDescription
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

        do {
            try await goalsService.updateGoal(updated)
            goals[index] = updated
            lastUpdatedAt = Date()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func deleteGoal(userId: String, goalId: String) async -> Bool {
        guard !isMutating else { return false }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        do {
            try await goalsService.deleteGoal(userId: userId, goalId: goalId)
            AnalyticsTracker.shared.track(.goalDeleted(goalId: goalId))
            goals.removeAll { $0.id == goalId }
            lastUpdatedAt = Date()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
