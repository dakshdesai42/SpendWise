import Foundation
import FirebaseFirestore

struct Goal: Identifiable, Codable, Equatable {
    @DocumentID var id: String?
    var title: String
    var targetAmount: Double
    var currentSaved: Double
    var targetDate: Date?
    var isActive: Bool

    var progress: Double {
        guard targetAmount > 0 else { return 0 }
        return min(currentSaved / targetAmount, 1.0)
    }

    var progressPercent: Int {
        Int(progress * 100)
    }

    var remaining: Double {
        max(targetAmount - currentSaved, 0)
    }

    init(
        id: String? = nil,
        title: String,
        targetAmount: Double,
        currentSaved: Double = 0,
        targetDate: Date? = nil,
        isActive: Bool = true
    ) {
        self.id = id
        self.title = title
        self.targetAmount = targetAmount
        self.currentSaved = currentSaved
        self.targetDate = targetDate
        self.isActive = isActive
    }
}

// MARK: - Firestore Conversion

extension Goal {
    init?(document: DocumentSnapshot) {
        guard let data = document.data() else { return nil }
        self.id = document.documentID
        self.title = data["title"] as? String ?? ""
        self.targetAmount = data["targetAmount"] as? Double ?? 0
        self.currentSaved = data["currentSaved"] as? Double ?? 0
        self.isActive = data["isActive"] as? Bool ?? true

        if let timestamp = data["targetDate"] as? Timestamp {
            self.targetDate = timestamp.dateValue()
        } else {
            self.targetDate = nil
        }
    }

    var firestoreData: [String: Any] {
        var data: [String: Any] = [
            "title": title,
            "targetAmount": targetAmount,
            "currentSaved": currentSaved,
            "isActive": isActive,
        ]
        if let targetDate {
            data["targetDate"] = Timestamp(date: targetDate)
        }
        return data
    }
}
