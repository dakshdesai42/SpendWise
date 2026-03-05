import Foundation
import FirebaseFirestore

actor GoalService {
    private let db = Firestore.firestore()

    private func goalsRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("goals")
    }

    // MARK: - Get Goals

    func getGoals(userId: String) async throws -> [Goal] {
        let snapshot = try await goalsRef(userId)
            .whereField("isActive", isEqualTo: true)
            .getDocuments()
        return snapshot.documents.compactMap { Goal(document: $0) }
    }

    // MARK: - Add Goal

    func addGoal(userId: String, goal: Goal) async throws -> String {
        let ref = goalsRef(userId).document()
        try await ref.setData(goal.firestoreData)
        return ref.documentID
    }

    // MARK: - Update Goal

    func updateGoal(userId: String, goal: Goal) async throws {
        guard let id = goal.id else { return }
        try await goalsRef(userId).document(id).updateData(goal.firestoreData)
    }

    // MARK: - Delete Goal

    func deleteGoal(userId: String, goalId: String) async throws {
        try await goalsRef(userId).document(goalId).delete()
    }

    // MARK: - Apply Underspend to Goals

    func applyUnderspend(userId: String, underspend: Double) async throws {
        let goals = try await getGoals(userId: userId)
        let activeGoals = goals.filter { $0.isActive && $0.currentSaved < $0.targetAmount }
        guard !activeGoals.isEmpty else { return }

        let share = underspend / Double(activeGoals.count)
        let batch = db.batch()

        for var goal in activeGoals {
            guard let id = goal.id else { continue }
            let newSaved = min(goal.currentSaved + share, goal.targetAmount)
            batch.updateData(["currentSaved": newSaved], forDocument: goalsRef(userId).document(id))
        }

        try await batch.commit()
    }
}
