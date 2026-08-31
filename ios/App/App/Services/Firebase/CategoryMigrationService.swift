import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

/// One-time migration service that backfills `categoryId` on expenses and recurring rules
/// by matching legacy `category` strings to seeded system category IDs.
final class CategoryMigrationService {
    private let db = Firestore.firestore()

    /// Runs the full migration for a user if not already done.
    /// - Steps:
    ///   1. Check `users/{userId}/metadata.categoryMigrationComplete`
    ///   2. Backfill expenses missing `categoryId`
    ///   3. Backfill recurring rules missing `categoryId`
    ///   4. Mark migration complete
    func migrateIfNeeded(userId: String) async throws {
        let metadataRef = db.collection("users").document(userId)

        let doc = try await metadataRef.getDocument()
        let data = doc.data() ?? [:]
        if data["categoryMigrationComplete"] as? Bool == true {
            return
        }

        try await migrateExpenses(userId: userId)
        try await migrateRecurringRules(userId: userId)

        try await metadataRef.setData([
            "categoryMigrationComplete": true,
            "categoryMigrationDate": FieldValue.serverTimestamp(),
        ], merge: true)
    }

    private func migrateExpenses(userId: String) async throws {
        let expensesRef = db.collection("users").document(userId).collection("expenses")

        // Fetch all expenses that don't have categoryId set
        let snapshot = try await expensesRef.getDocuments()

        var batch = db.batch()
        var batchCount = 0

        for doc in snapshot.documents {
            let data = doc.data()
            // Skip if already has categoryId
            if data["categoryId"] is String { continue }

            guard let categoryName = data["category"] as? String else { continue }
            let normalized = categoryName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

            if let systemId = DefaultCategories.legacyNameToSystemId[normalized] {
                batch.updateData([
                    "categoryId": systemId,
                    "revision": FieldValue.increment(Int64(1)),
                ], forDocument: doc.reference)
                batchCount += 1
            }

            // Commit in batches of 400 to stay under Firestore's 500 limit
            if batchCount >= 400 {
                try await batch.commit()
                batch = db.batch()
                batchCount = 0
            }
        }

        if batchCount > 0 {
            try await batch.commit()
        }
    }

    private func migrateRecurringRules(userId: String) async throws {
        let rulesRef = db.collection("users").document(userId).collection("recurringExpenses")

        let snapshot = try await rulesRef.getDocuments()

        var batch = db.batch()
        var batchCount = 0

        for doc in snapshot.documents {
            let data = doc.data()
            if data["categoryId"] is String { continue }

            guard let categoryName = data["category"] as? String else { continue }
            let normalized = categoryName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

            if let systemId = DefaultCategories.legacyNameToSystemId[normalized] {
                batch.updateData(["categoryId": systemId], forDocument: doc.reference)
                batchCount += 1
            }

            if batchCount >= 400 {
                try await batch.commit()
                batch = db.batch()
                batchCount = 0
            }
        }

        if batchCount > 0 {
            try await batch.commit()
        }
    }
}
