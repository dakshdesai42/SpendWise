import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseGoalsService: GoalsService {
    private let db = Firestore.firestore()

    func activeGoalsCount(userId: String) async throws -> Int {
        let snapshot = try await db.collection("users").document(userId)
            .collection("goals")
            .whereField("isActive", isEqualTo: true)
            .getDocuments()

        return snapshot.documents.filter { doc in
            let data = doc.data()
            let currentSaved = data["currentSaved"] as? Double ?? 0
            let targetAmount = data["targetAmount"] as? Double ?? 0
            return currentSaved < targetAmount
        }.count
    }
}
