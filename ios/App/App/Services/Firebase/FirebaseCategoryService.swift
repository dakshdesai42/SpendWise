import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseCategoryService: CategoryService {
    private let db = Firestore.firestore()
    private static let legacyPaletteHexes: Set<String> = [
        "#0A84FF", "#32D74B", "#FF9F0A", "#FF453A",
        "#BF5AF2", "#64D2FF", "#FF375F", "#8E8E93"
    ]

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
        let snapshot = try await categoriesCollection(userId: userId).getDocuments()
        let existingDocsById = Dictionary(uniqueKeysWithValues: snapshot.documents.map { ($0.documentID, $0) })
        let batch = db.batch()
        let allDefaults = DefaultCategories.all(userId: userId)
        var didStageChanges = false

        for category in allDefaults {
            let ref = categoriesCollection(userId: userId).document(category.id)
            if let existing = existingDocsById[category.id] {
                let data = existing.data()
                let existingColorHex = (data["colorHex"] as? String ?? "").uppercased()
                let existingIcon = data["icon"] as? String ?? "ellipsis.circle.fill"
                let existingName = (data["name"] as? String ?? "").lowercased()
                let shouldRefreshStyle =
                    (existingIcon == category.icon && Self.legacyPaletteHexes.contains(existingColorHex))
                    || (existingName == category.name.lowercased() && existingColorHex != category.colorHex.uppercased())

                guard shouldRefreshStyle else { continue }

                batch.updateData([
                    "colorHex": category.colorHex,
                    "sortOrder": category.sortOrder,
                    "updatedAt": FieldValue.serverTimestamp()
                ], forDocument: ref)
                didStageChanges = true
            } else {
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
                didStageChanges = true
            }
        }

        if didStageChanges {
            try await batch.commit()
        }
    }
}
