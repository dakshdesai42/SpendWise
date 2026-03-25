import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseExpensesService: ExpensesService {
    private let db = Firestore.firestore()

    private func expensesRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("expenses")
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        let snapshot = try await expensesRef(userId)
            .whereField("month", isEqualTo: month)
            .order(by: "date", descending: true)
            .getDocuments()

        return snapshot.documents.compactMap { doc -> Expense? in
            let data = doc.data()
            guard let date = FirestoreHelpers.toDate(data["date"]),
                  let amount = FirestoreHelpers.toDecimal(data["amount"]) else {
                return nil
            }
            return Expense(
                id: doc.documentID,
                userId: userId,
                note: data["note"] as? String ?? "",
                merchant: data["merchant"] as? String,
                category: data["category"] as? String ?? "other",
                categoryId: data["categoryId"] as? String,
                amount: amount,
                amountHome: FirestoreHelpers.toDecimal(data["amountHome"]),
                exchangeRate: FirestoreHelpers.toDecimal(data["exchangeRate"]),
                currency: data["currency"] as? String ?? "USD",
                date: date,
                month: data["month"] as? String,
                type: FirestoreHelpers.toEntryType(data["type"]),
                isRecurring: data["isRecurring"] as? Bool ?? false,
                isAvoidable: data["isAvoidable"] as? Bool ?? false,
                recurringId: data["recurringId"] as? String,
                recurringOccurrenceKey: data["recurringOccurrenceKey"] as? String
            )
        }
    }

    func addExpense(_ expense: Expense) async throws {
        let month = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date)

        var docData: [String: Any] = [
            "amount": FirestoreHelpers.toFirestoreNumber(expense.amount),
            "category": expense.category,
            "note": expense.note,
            "date": Timestamp(date: expense.date),
            "month": month,
            "type": expense.type.rawValue,
            "currency": expense.currency,
            "isRecurring": expense.isRecurring,
            "isAvoidable": expense.isAvoidable,
            "createdAt": FieldValue.serverTimestamp(),
        ]

        if let categoryId = expense.categoryId {
            docData["categoryId"] = categoryId
        }
        if let merchant = expense.merchant, !merchant.isEmpty {
            docData["merchant"] = merchant
        }
        if let recurringId = expense.recurringId {
            docData["recurringId"] = recurringId
        }
        if let recurringOccurrenceKey = expense.recurringOccurrenceKey {
            docData["recurringOccurrenceKey"] = recurringOccurrenceKey
        }
        if let amountHome = expense.amountHome {
            docData["amountHome"] = FirestoreHelpers.toFirestoreNumber(amountHome)
        }
        if let exchangeRate = expense.exchangeRate {
            docData["exchangeRate"] = FirestoreHelpers.toFirestoreNumber(exchangeRate)
        }

        try await expensesRef(expense.userId)
            .document(expense.id)
            .setData(docData)
        try await updateMonthlySummary(userId: expense.userId, month: month)
    }

    func updateExpense(_ expense: Expense) async throws {
        let month = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date)

        var docData: [String: Any] = [
            "amount": FirestoreHelpers.toFirestoreNumber(expense.amount),
            "category": expense.category,
            "note": expense.note,
            "date": Timestamp(date: expense.date),
            "month": month,
            "type": expense.type.rawValue,
            "currency": expense.currency,
            "isRecurring": expense.isRecurring,
            "isAvoidable": expense.isAvoidable,
        ]

        // Persist optional fields (use FieldValue.delete() to clear removed values)
        docData["categoryId"] = expense.categoryId ?? FieldValue.delete()
        docData["merchant"] = (expense.merchant?.isEmpty == false ? expense.merchant : nil) ?? FieldValue.delete()
        docData["recurringId"] = expense.recurringId ?? FieldValue.delete()
        docData["recurringOccurrenceKey"] = expense.recurringOccurrenceKey ?? FieldValue.delete()

        if let amountHome = expense.amountHome {
            docData["amountHome"] = FirestoreHelpers.toFirestoreNumber(amountHome)
        }
        if let exchangeRate = expense.exchangeRate {
            docData["exchangeRate"] = FirestoreHelpers.toFirestoreNumber(exchangeRate)
        }

        try await expensesRef(expense.userId)
            .document(expense.id)
            .updateData(docData)

        try await updateMonthlySummary(userId: expense.userId, month: month)
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        try await expensesRef(userId).document(expenseId).delete()
        try await updateMonthlySummary(userId: userId, month: month)
    }

    /// Updates the monthly summary. Pass `cachedExpenses` to skip refetching from Firestore.
    func updateMonthlySummary(userId: String, month: String, cachedExpenses: [Expense]? = nil) async throws {
        let allExpenses = cachedExpenses ?? (try await expenses(userId: userId, month: month))
        let spendingExpenses = allExpenses.filter { $0.type != .income }
        let incomeExpenses = allExpenses.filter { $0.type == .income }

        let totalSpent = spendingExpenses.reduce(Decimal.zero) { $0 + $1.amount }
        let totalSpentHome = spendingExpenses.reduce(Decimal.zero) {
            $0 + ($1.amountHome ?? $1.amount)
        }
        let totalIncome = incomeExpenses.reduce(Decimal.zero) { $0 + $1.amount }

        var categoryTotals: [String: Double] = [:]
        for expense in spendingExpenses {
            categoryTotals[CategoryResolver.key(for: expense), default: 0] += FirestoreHelpers.toFirestoreNumber(expense.amount)
        }

        let summaryRef = db.collection("users").document(userId)
            .collection("monthlySummaries").document(month)

        try await summaryRef.setData([
            "totalSpent": FirestoreHelpers.toFirestoreNumber(totalSpent),
            "totalSpentHome": FirestoreHelpers.toFirestoreNumber(totalSpentHome),
            "totalIncome": FirestoreHelpers.toFirestoreNumber(totalIncome),
            "categoryTotals": categoryTotals,
            "transactionCount": allExpenses.count,
            "updatedAt": FieldValue.serverTimestamp(),
        ], merge: true)
    }
}
