import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseBudgetService: BudgetDataService {
    private let db = Firestore.firestore()

    func monthlyBudget(userId: String, month: String) async throws -> Decimal? {
        let doc = try await db.collection("users").document(userId)
            .collection("budgets").document(month).getDocument()

        guard let data = doc.data(),
              let overall = FirestoreHelpers.toDecimal(data["overall"]) else {
            return nil
        }
        return overall
    }

    func loadBudget(userId: String, month: String) async throws -> BudgetData? {
        let doc = try await db.collection("users").document(userId)
            .collection("budgets").document(month).getDocument()

        guard let data = doc.data(),
              let overall = FirestoreHelpers.toDecimal(data["overall"]) else {
            return nil
        }

        let currency = data["currency"] as? String ?? "USD"

        var categories: [String: Decimal] = [:]
        if let catMap = data["categories"] as? [String: Any] {
            for (key, value) in catMap {
                if let decimal = FirestoreHelpers.toDecimal(value) {
                    categories[key] = decimal
                }
            }
        }

        return BudgetData(overall: overall, categories: categories, currency: currency)
    }

    func saveBudget(userId: String, month: String, budget: BudgetData) async throws {
        let ref = db.collection("users").document(userId)
            .collection("budgets").document(month)

        var categoriesMap: [String: Double] = [:]
        for (key, value) in budget.categories {
            categoriesMap[key] = FirestoreHelpers.toFirestoreNumber(value)
        }

        let payload: [String: Any] = [
            "month": month,
            "overall": FirestoreHelpers.toFirestoreNumber(budget.overall),
            "categories": categoriesMap,
            "currency": budget.currency,
            "createdAt": FieldValue.serverTimestamp(),
        ]

        try await ref.setData(payload)
    }

    func deleteBudget(userId: String, month: String) async throws {
        let ref = db.collection("users").document(userId)
            .collection("budgets").document(month)
        try await ref.delete()
    }
}
