import Foundation
import FirebaseFirestore

// MARK: - Transaction Type

enum TransactionType: String, Codable, CaseIterable, Identifiable {
    case expense
    case income

    var id: String { rawValue }

    var label: String {
        switch self {
        case .expense: return "Expense"
        case .income: return "Income"
        }
    }
}

// MARK: - Expense Model

struct Expense: Identifiable, Codable, Equatable, Hashable {
    @DocumentID var id: String?
    var amount: Double
    var amountHome: Double?
    var exchangeRate: Double?
    var category: String
    var date: Date
    var note: String?
    var type: TransactionType
    var isRecurring: Bool
    var frequency: String?
    var recurringId: String?
    var recurringOccurrenceKey: String?
    var fingerprint: String?
    var month: String?

    var isIncome: Bool { type == .income }

    var monthKey: String {
        month ?? DateHelpers.monthKey(from: date)
    }

    enum CodingKeys: String, CodingKey {
        case id, amount, amountHome, exchangeRate, category, date, note
        case type, isRecurring, frequency, recurringId
        case recurringOccurrenceKey, fingerprint, month
    }

    init(
        id: String? = nil,
        amount: Double,
        amountHome: Double? = nil,
        exchangeRate: Double? = nil,
        category: String,
        date: Date = Date(),
        note: String? = nil,
        type: TransactionType = .expense,
        isRecurring: Bool = false,
        frequency: String? = nil,
        recurringId: String? = nil,
        recurringOccurrenceKey: String? = nil,
        fingerprint: String? = nil,
        month: String? = nil
    ) {
        self.id = id
        self.amount = amount
        self.amountHome = amountHome
        self.exchangeRate = exchangeRate
        self.category = category
        self.date = date
        self.note = note
        self.type = type
        self.isRecurring = isRecurring
        self.frequency = frequency
        self.recurringId = recurringId
        self.recurringOccurrenceKey = recurringOccurrenceKey
        self.fingerprint = fingerprint
        self.month = month
    }
}

// MARK: - Firestore Conversion

extension Expense {
    init?(document: DocumentSnapshot) {
        guard let data = document.data() else { return nil }
        self.id = document.documentID
        self.amount = data["amount"] as? Double ?? 0
        self.amountHome = data["amountHome"] as? Double
        self.exchangeRate = data["exchangeRate"] as? Double
        self.category = data["category"] as? String ?? "other"
        self.note = data["note"] as? String
        self.isRecurring = data["isRecurring"] as? Bool ?? false
        self.frequency = data["frequency"] as? String
        self.recurringId = data["recurringId"] as? String
        self.recurringOccurrenceKey = data["recurringOccurrenceKey"] as? String
        self.fingerprint = data["fingerprint"] as? String
        self.month = data["month"] as? String

        // Parse type
        let typeRaw = data["type"] as? String ?? "expense"
        self.type = TransactionType(rawValue: typeRaw) ?? .expense

        // Parse date
        if let timestamp = data["date"] as? Timestamp {
            self.date = timestamp.dateValue()
        } else if let dateString = data["date"] as? String {
            self.date = DateHelpers.parseDate(dateString) ?? Date()
        } else {
            self.date = Date()
        }
    }

    var firestoreData: [String: Any] {
        var data: [String: Any] = [
            "amount": amount,
            "category": category,
            "date": Timestamp(date: date),
            "month": monthKey,
            "type": type.rawValue,
            "note": note ?? "",
            "isRecurring": isRecurring,
        ]
        if let amountHome { data["amountHome"] = amountHome }
        if let exchangeRate { data["exchangeRate"] = exchangeRate }
        if let frequency { data["frequency"] = frequency }
        if let recurringId { data["recurringId"] = recurringId }
        if let recurringOccurrenceKey { data["recurringOccurrenceKey"] = recurringOccurrenceKey }
        if let fingerprint { data["fingerprint"] = fingerprint }
        return data
    }
}
