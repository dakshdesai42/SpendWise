import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseGoalsService: GoalsDataService {
    private let db = Firestore.firestore()

    private func goalsCollection(userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("goals")
    }

    func activeGoalsCount(userId: String) async throws -> Int {
        let goals = try await loadGoals(userId: userId)
        return goals.filter { $0.isActive && $0.currentSaved < $0.targetAmount }.count
    }

    func loadGoals(userId: String) async throws -> [SavingsGoal] {
        let snapshot = try await goalsCollection(userId: userId).getDocuments()
        return snapshot.documents.compactMap { doc -> SavingsGoal? in
            let data = doc.data()
            guard let name = data["name"] as? String,
                  let targetAmount = data["targetAmount"] as? NSNumber,
                  let currentSaved = data["currentSaved"] as? NSNumber else { return nil }

            let deadline: Date?
            if let ts = data["deadline"] as? Timestamp {
                deadline = ts.dateValue()
            } else {
                deadline = nil
            }

            let createdAt: Date
            if let ts = data["createdAt"] as? Timestamp {
                createdAt = ts.dateValue()
            } else {
                createdAt = Date()
            }

            return SavingsGoal(
                id: doc.documentID,
                userId: userId,
                name: name,
                targetAmount: Decimal(targetAmount.doubleValue),
                currentSaved: Decimal(currentSaved.doubleValue),
                deadline: deadline,
                icon: data["icon"] as? String ?? "star.fill",
                isActive: data["isActive"] as? Bool ?? true,
                createdAt: createdAt
            )
        }
    }

    func addGoal(_ goal: SavingsGoal) async throws {
        var data: [String: Any] = [
            "name": goal.name,
            "targetAmount": NSDecimalNumber(decimal: goal.targetAmount).doubleValue,
            "currentSaved": NSDecimalNumber(decimal: goal.currentSaved).doubleValue,
            "icon": goal.icon,
            "isActive": goal.isActive,
            "createdAt": FieldValue.serverTimestamp()
        ]
        if let deadline = goal.deadline {
            data["deadline"] = Timestamp(date: deadline)
        }

        try await goalsCollection(userId: goal.userId).document(goal.id).setData(data)
    }

    func updateGoal(_ goal: SavingsGoal) async throws {
        var data: [String: Any] = [
            "name": goal.name,
            "targetAmount": NSDecimalNumber(decimal: goal.targetAmount).doubleValue,
            "currentSaved": NSDecimalNumber(decimal: goal.currentSaved).doubleValue,
            "icon": goal.icon,
            "isActive": goal.isActive,
            "updatedAt": FieldValue.serverTimestamp()
        ]
        if let deadline = goal.deadline {
            data["deadline"] = Timestamp(date: deadline)
        } else {
            data["deadline"] = FieldValue.delete()
        }

        try await goalsCollection(userId: goal.userId).document(goal.id).updateData(data)
    }

    func deleteGoal(userId: String, goalId: String) async throws {
        try await goalsCollection(userId: userId).document(goalId).delete()
    }

    func addSavings(userId: String, goalId: String, amount: Decimal) async throws {
        let increment = NSDecimalNumber(decimal: amount).doubleValue
        try await goalsCollection(userId: userId).document(goalId).updateData([
            "currentSaved": FieldValue.increment(increment),
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }
}
