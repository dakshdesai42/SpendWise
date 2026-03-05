import Foundation
import FirebaseFirestore

// MARK: - Frequency

enum BillFrequency: String, Codable, CaseIterable, Identifiable {
    case daily
    case weekly
    case monthly
    case yearly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        case .yearly: return "Yearly"
        }
    }

    var icon: String {
        switch self {
        case .daily: return "clock"
        case .weekly: return "calendar.badge.clock"
        case .monthly: return "calendar"
        case .yearly: return "calendar.circle"
        }
    }
}

// MARK: - Recurring Bill Model

struct RecurringBill: Identifiable, Codable, Equatable {
    @DocumentID var id: String?
    var amount: Double
    var amountHome: Double?
    var exchangeRate: Double?
    var category: String
    var note: String?
    var frequency: BillFrequency
    var dueDate: Date?
    var startDate: Date?
    var isActive: Bool

    init(
        id: String? = nil,
        amount: Double,
        amountHome: Double? = nil,
        exchangeRate: Double? = nil,
        category: String,
        note: String? = nil,
        frequency: BillFrequency = .monthly,
        dueDate: Date? = nil,
        startDate: Date? = nil,
        isActive: Bool = true
    ) {
        self.id = id
        self.amount = amount
        self.amountHome = amountHome
        self.exchangeRate = exchangeRate
        self.category = category
        self.note = note
        self.frequency = frequency
        self.dueDate = dueDate
        self.startDate = startDate
        self.isActive = isActive
    }
}

// MARK: - Firestore Conversion

extension RecurringBill {
    init?(document: DocumentSnapshot) {
        guard let data = document.data() else { return nil }
        self.id = document.documentID
        self.amount = data["amount"] as? Double ?? 0
        self.amountHome = data["amountHome"] as? Double
        self.exchangeRate = data["exchangeRate"] as? Double
        self.category = data["category"] as? String ?? "other"
        self.note = data["note"] as? String
        self.isActive = data["isActive"] as? Bool ?? true

        let freqRaw = data["frequency"] as? String ?? "monthly"
        self.frequency = BillFrequency(rawValue: freqRaw) ?? .monthly

        if let ts = data["dueDate"] as? Timestamp { self.dueDate = ts.dateValue() }
        else { self.dueDate = nil }
        if let ts = data["startDate"] as? Timestamp { self.startDate = ts.dateValue() }
        else { self.startDate = nil }
    }

    var firestoreData: [String: Any] {
        var result: [String: Any] = [
            "amount": amount,
            "category": category,
            "note": note ?? "",
            "frequency": frequency.rawValue,
            "isActive": isActive,
        ]
        if let amountHome { result["amountHome"] = amountHome }
        if let exchangeRate { result["exchangeRate"] = exchangeRate }
        if let dueDate { result["dueDate"] = Timestamp(date: dueDate) }
        if let startDate { result["startDate"] = Timestamp(date: startDate) }
        return result
    }
}
