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
            goals.insert(goal, at: 0)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func addSavings(userId: String, goalId: String, amount: Decimal) async -> Bool {
        guard !isMutating else { return false }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        do {
            try await goalsService.addSavings(userId: userId, goalId: goalId, amount: amount)
            if let index = goals.firstIndex(where: { $0.id == goalId }) {
                goals[index].currentSaved += amount
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func updateGoal(goalId: String, name: String, targetAmount: Decimal, deadline: Date?, icon: String) async -> Bool {
        guard !isMutating else { return false }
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
            goals.removeAll { $0.id == goalId }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
