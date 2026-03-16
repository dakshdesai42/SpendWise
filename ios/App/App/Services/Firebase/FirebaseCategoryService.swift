import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseCategoryService: CategoryService {
    private let db = Firestore.firestore()

    private func categoriesCollection(userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("categories")
    }

    func loadCategories(userId: String) async throws -> [SpendCategory] {
        let snapshot = try await categoriesCollection(userId: userId).getDocuments()
        return snapshot.documents.compactMap { doc -> SpendCategory? in
            let data = doc.data()
            guard let name = data["name"] as? String,
                  let typeRaw = data["type"] as? String,
                  let type = CategoryType(rawValue: typeRaw) else { return nil }

            return SpendCategory(
                id: doc.documentID,
                userId: userId,
                name: name,
                type: type,
                icon: data["icon"] as? String ?? "ellipsis.circle.fill",
                colorHex: data["colorHex"] as? String ?? "#8E8E93",
                sortOrder: data["sortOrder"] as? Int ?? 0,
                isSystem: data["isSystem"] as? Bool ?? false,
                isArchived: data["isArchived"] as? Bool ?? false
            )
        }
    }

    func addCategory(_ category: SpendCategory) async throws {
        let data: [String: Any] = [
            "name": category.name,
            "type": category.type.rawValue,
            "icon": category.icon,
            "colorHex": category.colorHex,
            "sortOrder": category.sortOrder,
            "isSystem": category.isSystem,
            "isArchived": category.isArchived,
            "createdAt": FieldValue.serverTimestamp()
        ]
        try await categoriesCollection(userId: category.userId).document(category.id).setData(data)
    }

    func updateCategory(_ category: SpendCategory) async throws {
        let data: [String: Any] = [
            "name": category.name,
            "type": category.type.rawValue,
            "icon": category.icon,
            "colorHex": category.colorHex,
            "sortOrder": category.sortOrder,
            "isArchived": category.isArchived,
            "updatedAt": FieldValue.serverTimestamp()
        ]
        try await categoriesCollection(userId: category.userId).document(category.id).updateData(data)
    }

    func archiveCategory(userId: String, categoryId: String) async throws {
        try await categoriesCollection(userId: userId).document(categoryId).updateData([
            "isArchived": true,
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    func restoreCategory(userId: String, categoryId: String) async throws {
        try await categoriesCollection(userId: userId).document(categoryId).updateData([
            "isArchived": false,
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    func seedDefaultCategories(userId: String) async throws {
        let existing = try await categoriesCollection(userId: userId).limit(to: 1).getDocuments()
        guard existing.documents.isEmpty else { return }

        let batch = db.batch()
        let allDefaults = DefaultCategories.all(userId: userId)
        for category in allDefaults {
            let ref = categoriesCollection(userId: userId).document(category.id)
            batch.setData([
                "name": category.name,
                "type": category.type.rawValue,
                "icon": category.icon,
                "colorHex": category.colorHex,
                "sortOrder": category.sortOrder,
                "isSystem": category.isSystem,
                "isArchived": false,
                "createdAt": FieldValue.serverTimestamp()
            ], forDocument: ref)
        }
        try await batch.commit()
    }
}
