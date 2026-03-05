import Foundation
import FirebaseFirestore

struct Budget: Identifiable, Codable, Equatable {
    @DocumentID var id: String?
    var month: String
    var overall: Double
    var categories: [String: Double]
    var currency: String?

    init(
        id: String? = nil,
        month: String = DateHelpers.currentMonthKey(),
        overall: Double = 0,
        categories: [String: Double] = [:],
        currency: String? = nil
    ) {
        self.id = id
        self.month = month
        self.overall = overall
        self.categories = categories
        self.currency = currency
    }
}

// MARK: - Firestore Conversion

extension Budget {
    init?(document: DocumentSnapshot) {
        guard let data = document.data() else { return nil }
        self.id = document.documentID
        self.month = data["month"] as? String ?? ""
        self.overall = data["overall"] as? Double ?? 0
        self.currency = data["currency"] as? String

        if let cats = data["categories"] as? [String: Any] {
            self.categories = cats.compactMapValues { $0 as? Double }
        } else {
            self.categories = [:]
        }
    }

    var firestoreData: [String: Any] {
        var data: [String: Any] = [
            "month": month,
            "overall": overall,
            "categories": categories,
        ]
        if let currency { data["currency"] = currency }
        return data
    }
}
