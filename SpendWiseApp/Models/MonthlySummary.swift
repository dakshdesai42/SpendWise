import Foundation
import FirebaseFirestore

struct MonthlySummary: Codable, Equatable {
    var categoryTotals: [String: Double]
    var totalSpent: Double
    var totalSpentHome: Double?
    var transactionCount: Int

    init(
        categoryTotals: [String: Double] = [:],
        totalSpent: Double = 0,
        totalSpentHome: Double? = nil,
        transactionCount: Int = 0
    ) {
        self.categoryTotals = categoryTotals
        self.totalSpent = totalSpent
        self.totalSpentHome = totalSpentHome
        self.transactionCount = transactionCount
    }

    var topCategory: String? {
        categoryTotals.max(by: { $0.value < $1.value })?.key
    }

    var sortedCategories: [(category: String, amount: Double)] {
        categoryTotals
            .sorted { $0.value > $1.value }
            .map { (category: $0.key, amount: $0.value) }
    }
}

// MARK: - Firestore Conversion

extension MonthlySummary {
    init?(document: DocumentSnapshot) {
        guard let data = document.data() else { return nil }
        self.totalSpent = data["totalSpent"] as? Double ?? 0
        self.totalSpentHome = data["totalSpentHome"] as? Double
        self.transactionCount = data["transactionCount"] as? Int ?? 0

        if let cats = data["categoryTotals"] as? [String: Any] {
            self.categoryTotals = cats.compactMapValues { $0 as? Double }
        } else {
            self.categoryTotals = [:]
        }
    }

    var firestoreData: [String: Any] {
        var data: [String: Any] = [
            "categoryTotals": categoryTotals,
            "totalSpent": totalSpent,
            "transactionCount": transactionCount,
        ]
        if let totalSpentHome { data["totalSpentHome"] = totalSpentHome }
        return data
    }
}

// MARK: - Build from Expenses

extension MonthlySummary {
    static func from(expenses: [Expense]) -> MonthlySummary {
        let spending = expenses.filter { $0.type != .income }
        let totalSpent = spending.reduce(0) { $0 + $1.amount }
        let totalSpentHome = spending.reduce(0) { $0 + ($1.amountHome ?? 0) }

        var categoryTotals: [String: Double] = [:]
        for expense in spending {
            categoryTotals[expense.category, default: 0] += expense.amount
        }

        return MonthlySummary(
            categoryTotals: categoryTotals,
            totalSpent: totalSpent,
            totalSpentHome: totalSpentHome,
            transactionCount: spending.count
        )
    }
}
