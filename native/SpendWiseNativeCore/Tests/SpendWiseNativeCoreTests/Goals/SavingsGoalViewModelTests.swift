import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
@Suite("SavingsGoalViewModel")
struct SavingsGoalViewModelTests {

    // MARK: - Load

    @Test("Load fetches goals and sorts by createdAt descending")
    func loadSortsGoalsByCreatedAtDescending() async throws {
        let older = SavingsGoal(
            id: "g1", userId: "u1", name: "Vacation",
            targetAmount: 2000, currentSaved: 500,
            createdAt: Date(timeIntervalSince1970: 1_000_000)
        )
        let newer = SavingsGoal(
            id: "g2", userId: "u1", name: "Laptop",
            targetAmount: 1500, currentSaved: 300,
            createdAt: Date(timeIntervalSince1970: 2_000_000)
        )

        let stub = GoalsDataServiceStub(loadGoalsHandler: { _ in [older, newer] })
        let vm = SavingsGoalViewModel(goalsService: stub)

        await vm.load(userId: "u1")

        try #require(vm.goals.count == 2)
        #expect(vm.goals[0].id == "g2") // newer first
        #expect(vm.goals[1].id == "g1")
        #expect(vm.isLoading == false)
        #expect(vm.errorMessage == nil)
    }

    @Test("Load sets error on service failure")
    func loadSetsErrorOnFailure() async {
        let stub = GoalsDataServiceStub(loadGoalsHandler: { _ in
            throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Network error"])
        })
        let vm = SavingsGoalViewModel(goalsService: stub)

        await vm.load(userId: "u1")

        #expect(vm.goals.isEmpty)
        #expect(vm.errorMessage == "Network error")
        #expect(vm.isLoading == false)
    }

    @Test("Load clears previous error on success")
    func loadClearsPreviousError() async throws {
        var shouldFail = true
        let stub = GoalsDataServiceStub(loadGoalsHandler: { _ in
            if shouldFail {
                throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Fail"])
            }
            return [SavingsGoal(id: "g1", userId: "u1", name: "Goal", targetAmount: 100)]
        })
        let vm = SavingsGoalViewModel(goalsService: stub)

        await vm.load(userId: "u1")
        #expect(vm.errorMessage == "Fail")

        shouldFail = false
        await vm.load(userId: "u1")
        #expect(vm.errorMessage == nil)
        try #require(vm.goals.count == 1)
    }

    // MARK: - Add Goal

    @Test("addGoal inserts new goal at front of array")
    func addGoalInsertsAtFront() async throws {
        let existing = SavingsGoal(
            id: "g1", userId: "u1", name: "Existing",
            targetAmount: 500, createdAt: Date(timeIntervalSince1970: 1_000_000)
        )
        var addedGoal: SavingsGoal?
        let stub = GoalsDataServiceStub(
            loadGoalsHandler: { _ in [existing] },
            addGoalHandler: { goal in addedGoal = goal }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        let result = await vm.addGoal(userId: "u1", name: "New Goal", targetAmount: 1000, deadline: nil, icon: "airplane")

        #expect(result == true)
        try #require(vm.goals.count == 2)
        #expect(vm.goals[0].name == "New Goal")
        #expect(vm.goals[0].targetAmount == 1000)
        #expect(vm.goals[0].icon == "airplane")
        #expect(vm.goals[0].currentSaved == .zero)
        #expect(addedGoal != nil)
        #expect(addedGoal?.name == "New Goal")
    }

    @Test("addGoal lands optimistically, then rolls back on service failure")
    func addGoalRollsBackOnFailure() async throws {
        let stub = GoalsDataServiceStub(addGoalHandler: { _ in
            throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Write failed"])
        })
        let vm = SavingsGoalViewModel(goalsService: stub)

        let result = await vm.addGoal(userId: "u1", name: "Goal", targetAmount: 100, deadline: nil, icon: "star.fill")

        // CONTRACT CHANGE (finding 24): the write is awaited, so the returned
        // Bool is the real outcome and the rollback has already happened.
        #expect(result == false)
        #expect(vm.goals.isEmpty)
        #expect(vm.errorMessage == "Write failed")
    }

    @Test("back-to-back adds both land under optimistic writes")
    func addGoalBackToBack() async throws {
        let stub = GoalsDataServiceStub(addGoalHandler: { _ in
            try await Task.sleep(nanoseconds: 50_000_000) // slow network confirm
        })
        let vm = SavingsGoalViewModel(goalsService: stub)

        // Optimistic writes only hold the mutation guard for the local
        // apply — a slow network confirm never blocks the next entry.
        let first = await vm.addGoal(userId: "u1", name: "First", targetAmount: 100, deadline: nil, icon: "star.fill")
        let second = await vm.addGoal(userId: "u1", name: "Second", targetAmount: 200, deadline: nil, icon: "star.fill")

        #expect(first == true)
        #expect(second == true)
        try #require(vm.goals.count == 2)
    }

    // MARK: - Add Savings

    @Test("addSavings increments currentSaved on matching goal")
    func addSavingsIncrementsCurrentSaved() async {
        let goal = SavingsGoal(
            id: "g1", userId: "u1", name: "Vacation",
            targetAmount: 2000, currentSaved: 500
        )
        var capturedArgs: (userId: String, goalId: String, amount: Decimal)?
        let stub = GoalsDataServiceStub(
            loadGoalsHandler: { _ in [goal] },
            addSavingsHandler: { userId, goalId, amount in
                capturedArgs = (userId, goalId, amount)
            }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        let result = await vm.addSavings(userId: "u1", goalId: "g1", amount: 250)

        #expect(result == true)
        #expect(vm.goals[0].currentSaved == 750) // 500 + 250
        #expect(capturedArgs?.goalId == "g1")
        #expect(capturedArgs?.amount == 250)
    }

    @Test("addSavings does not modify goals if goalId not found")
    func addSavingsIgnoresUnknownGoalId() async {
        let goal = SavingsGoal(
            id: "g1", userId: "u1", name: "Vacation",
            targetAmount: 2000, currentSaved: 500
        )
        let stub = GoalsDataServiceStub(loadGoalsHandler: { _ in [goal] })
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        let result = await vm.addSavings(userId: "u1", goalId: "nonexistent", amount: 100)

        #expect(result == false) // nothing landed locally, nothing pretended to
        #expect(vm.goals[0].currentSaved == 500) // unchanged
    }

    @Test("addSavings lands optimistically, then rolls back on service failure")
    func addSavingsRollsBackOnFailure() async {
        let goal = SavingsGoal(
            id: "g1", userId: "u1", name: "Vacation",
            targetAmount: 2000, currentSaved: 500
        )
        let stub = GoalsDataServiceStub(
            loadGoalsHandler: { _ in [goal] },
            addSavingsHandler: { _, _, _ in
                throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Quota exceeded"])
            }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        // CONTRACT CHANGE (finding 24). This used to assert `result == true`
        // and a state that had not yet reverted, because the write was fired
        // into an unawaited Task and the Bool was returned immediately.
        // Callers read that Bool as "saved" — GoalContributionSheet plays a
        // success haptic and dismisses on it — so a rejected write was
        // reported as a success and then rolled back behind a screen the user
        // had already left. The method now awaits the write and returns its
        // real outcome; the optimistic change still lands first, so the UI is
        // just as instant, and by the time this returns the state is settled.
        let result = await vm.addSavings(userId: "u1", goalId: "g1", amount: 100)

        #expect(result == false)
        #expect(vm.goals[0].currentSaved == 500)   // reverted, not left at 600
        #expect(vm.errorMessage == "Quota exceeded")
    }

    /// Lets fire-and-forget confirm tasks run to completion.
    static func settleBackgroundTasks() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    // MARK: - Delete Goal

    @Test("deleteGoal removes goal from local array")
    func deleteGoalRemovesFromArray() async throws {
        let g1 = SavingsGoal(id: "g1", userId: "u1", name: "Vacation", targetAmount: 2000)
        let g2 = SavingsGoal(id: "g2", userId: "u1", name: "Laptop", targetAmount: 1500)
        var deletedIds: [String] = []
        let stub = GoalsDataServiceStub(
            loadGoalsHandler: { _ in [g1, g2] },
            deleteGoalHandler: { _, goalId in deletedIds.append(goalId) }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        let result = await vm.deleteGoal(userId: "u1", goalId: "g1")

        #expect(result == true)
        try #require(vm.goals.count == 1)
        #expect(vm.goals[0].id == "g2")
        #expect(deletedIds == ["g1"])
    }

    @Test("deleteGoal returns false on failure and preserves goals")
    func deleteGoalReturnsFalseOnFailure() async throws {
        let g1 = SavingsGoal(id: "g1", userId: "u1", name: "Vacation", targetAmount: 2000)
        let stub = GoalsDataServiceStub(
            loadGoalsHandler: { _ in [g1] },
            deleteGoalHandler: { _, _ in
                throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Permission denied"])
            }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        // CONTRACT CHANGE (finding 24). This used to assert `result == true`
        // and a state that had not yet reverted, because the write was fired
        // into an unawaited Task and the Bool was returned immediately.
        // Callers read that Bool as "saved" — GoalContributionSheet plays a
        // success haptic and dismisses on it — so a rejected write was
        // reported as a success and then rolled back behind a screen the user
        // had already left. The method now awaits the write and returns its
        // real outcome; the optimistic change still lands first, so the UI is
        // just as instant, and by the time this returns the state is settled.
        let result = await vm.deleteGoal(userId: "u1", goalId: "g1")

        #expect(result == false)
        try #require(vm.goals.count == 1)          // restored, not left removed
        #expect(vm.errorMessage == "Permission denied")
    }

    @Test("deleteGoal for nonexistent id still succeeds")
    func deleteGoalNonexistentId() async throws {
        let g1 = SavingsGoal(id: "g1", userId: "u1", name: "Vacation", targetAmount: 2000)
        let stub = GoalsDataServiceStub(loadGoalsHandler: { _ in [g1] })
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        let result = await vm.deleteGoal(userId: "u1", goalId: "nonexistent")

        #expect(result == false) // nothing local to delete, nothing pretended
        try #require(vm.goals.count == 1) // original still there
    }

    // MARK: - Persistence across reloads (the bug scenario)

    @Test("Added goal persists when VM is reloaded from service")
    func addedGoalPersistsAcrossReloads() async throws {
        var storedGoals: [SavingsGoal] = []
        let stub = GoalsDataServiceStub(
            loadGoalsHandler: { _ in storedGoals },
            addGoalHandler: { goal in storedGoals.append(goal) }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)

        // Initially empty
        await vm.load(userId: "u1")
        #expect(vm.goals.isEmpty)

        // Add a goal
        let added = await vm.addGoal(userId: "u1", name: "Vacation", targetAmount: 2000, deadline: nil, icon: "airplane")
        #expect(added == true)
        try #require(vm.goals.count == 1)

        // Reload from service — goal should still be there (simulates reopening the view)
        await vm.load(userId: "u1")
        try #require(vm.goals.count == 1)
        #expect(vm.goals[0].name == "Vacation")
    }

    @Test("Same VM instance shows goals after add without reload")
    func sameVMShowsGoalsWithoutReload() async throws {
        let stub = GoalsDataServiceStub(
            addGoalHandler: { _ in }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)

        // Don't call load() first — simulate fresh VM
        let added = await vm.addGoal(userId: "u1", name: "Laptop", targetAmount: 1500, deadline: nil, icon: "laptopcomputer")
        #expect(added == true)
        try #require(vm.goals.count == 1)
        #expect(vm.goals[0].name == "Laptop")
        #expect(vm.goals[0].currentSaved == .zero)
    }

    // MARK: - Update Goal

    @Test("updateGoal modifies name, target, deadline, icon in place")
    func updateGoalModifiesFields() async throws {
        let deadline = Calendar.current.date(byAdding: .month, value: 6, to: Date())!
        let goal = SavingsGoal(id: "g1", userId: "u1", name: "Vacation", targetAmount: 2000, currentSaved: 500)
        var updatedGoal: SavingsGoal?
        let stub = GoalsDataServiceStub(
            loadGoalsHandler: { _ in [goal] },
            updateGoalHandler: { g in updatedGoal = g }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        let result = await vm.updateGoal(goalId: "g1", name: "Beach Trip", targetAmount: 3000, deadline: deadline, icon: "airplane")

        #expect(result == true)
        try #require(vm.goals.count == 1)
        #expect(vm.goals[0].name == "Beach Trip")
        #expect(vm.goals[0].targetAmount == 3000)
        #expect(vm.goals[0].deadline == deadline)
        #expect(vm.goals[0].icon == "airplane")
        #expect(vm.goals[0].currentSaved == 500) // preserved
        #expect(updatedGoal?.name == "Beach Trip")
    }

    @Test("updateGoal returns false for nonexistent goalId")
    func updateGoalNonexistentId() async {
        let goal = SavingsGoal(id: "g1", userId: "u1", name: "Vacation", targetAmount: 2000)
        let stub = GoalsDataServiceStub(loadGoalsHandler: { _ in [goal] })
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        let result = await vm.updateGoal(goalId: "nonexistent", name: "New", targetAmount: 100, deadline: nil, icon: "star.fill")

        #expect(result == false)
        #expect(vm.goals[0].name == "Vacation") // unchanged
    }

    @Test("updateGoal returns false on service failure and preserves original")
    func updateGoalReturnsFalseOnFailure() async {
        let goal = SavingsGoal(id: "g1", userId: "u1", name: "Vacation", targetAmount: 2000)
        let stub = GoalsDataServiceStub(
            loadGoalsHandler: { _ in [goal] },
            updateGoalHandler: { _ in
                throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Update failed"])
            }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        let result = await vm.updateGoal(goalId: "g1", name: "Changed", targetAmount: 5000, deadline: nil, icon: "gift.fill")

        #expect(result == false)
        #expect(vm.goals[0].name == "Vacation") // rolled back
        #expect(vm.goals[0].targetAmount == 2000) // rolled back
        #expect(vm.errorMessage == "Update failed")
    }

    @Test("updateGoal persists changes when reloaded from service")
    func updateGoalPersistsAcrossReloads() async {
        var storedGoals = [
            SavingsGoal(id: "g1", userId: "u1", name: "Vacation", targetAmount: 2000)
        ]
        let stub = GoalsDataServiceStub(
            loadGoalsHandler: { _ in storedGoals },
            updateGoalHandler: { goal in
                if let idx = storedGoals.firstIndex(where: { $0.id == goal.id }) {
                    storedGoals[idx] = goal
                }
            }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        let result = await vm.updateGoal(goalId: "g1", name: "Beach Trip", targetAmount: 3000, deadline: nil, icon: "airplane")
        #expect(result == true)

        await vm.load(userId: "u1")
        #expect(vm.goals[0].name == "Beach Trip")
        #expect(vm.goals[0].targetAmount == 3000)
    }

    @Test("Savings added locally are visible when reloaded from service")
    func savingsVisibleAfterReload() async {
        var storedGoals = [
            SavingsGoal(id: "g1", userId: "u1", name: "Vacation", targetAmount: 2000, currentSaved: 500)
        ]
        let stub = GoalsDataServiceStub(
            loadGoalsHandler: { _ in storedGoals },
            addSavingsHandler: { _, goalId, amount in
                if let idx = storedGoals.firstIndex(where: { $0.id == goalId }) {
                    storedGoals[idx].currentSaved += amount
                }
            }
        )
        let vm = SavingsGoalViewModel(goalsService: stub)
        await vm.load(userId: "u1")

        // Add savings locally
        let result = await vm.addSavings(userId: "u1", goalId: "g1", amount: 300)
        #expect(result == true)
        #expect(vm.goals[0].currentSaved == 800) // local update

        // Reload from service — service should also have 800
        await vm.load(userId: "u1")
        #expect(vm.goals[0].currentSaved == 800)
    }
}
