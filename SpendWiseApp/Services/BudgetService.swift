import Foundation
import FirebaseFirestore

actor BudgetService {
    private let db = Firestore.firestore()

    private func budgetsRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("budgets")
    }

    // MARK: - Get Budget

    func getBudget(userId: String, month: String) async throws -> Budget? {
        let doc = try await budgetsRef(userId).document(month).getDocument()
        guard doc.exists else { return nil }
        return Budget(document: doc)
    }

    // MARK: - Set Budget

    func setBudget(userId: String, budget: Budget) async throws {
        try await budgetsRef(userId).document(budget.month).setData(budget.firestoreData, merge: true)
    }

    // MARK: - Delete Budget

    func deleteBudget(userId: String, month: String) async throws {
        try await budgetsRef(userId).document(month).delete()
    }
}
