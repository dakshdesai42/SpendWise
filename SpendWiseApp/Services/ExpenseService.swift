import Foundation
import FirebaseFirestore

actor ExpenseService {
    private let db = Firestore.firestore()

    private func expensesRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("expenses")
    }

    private func summariesRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("monthlySummaries")
    }

    private func skipsRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("recurringSkips")
    }

    // MARK: - Add Expense

    func addExpense(userId: String, expense: Expense) async throws -> String {
        let ref = expensesRef(userId).document()
        var data = expense.firestoreData
        data["createdAt"] = FieldValue.serverTimestamp()
        try await ref.setData(data)
        try await updateMonthlySummary(userId: userId, month: expense.monthKey)
        return ref.documentID
    }

    // MARK: - Update Expense

    func updateExpense(userId: String, expense: Expense) async throws {
        guard let id = expense.id else { return }
        try await expensesRef(userId).document(id).updateData(expense.firestoreData)
        try await updateMonthlySummary(userId: userId, month: expense.monthKey)
    }

    // MARK: - Delete Expense

    func deleteExpense(userId: String, expense: Expense) async throws {
        guard let id = expense.id else { return }
        let month = expense.monthKey

        // If it's a recurring occurrence, mark it as skipped
        if expense.isRecurring, let key = expense.recurringOccurrenceKey {
            try await markRecurringSkipped(userId: userId, key: key)
        }

        try await expensesRef(userId).document(id).delete()
        try await updateMonthlySummary(userId: userId, month: month)
    }

    // MARK: - Fetch by Month

    func getExpensesByMonth(userId: String, month: String) async throws -> [Expense] {
        let snapshot = try await expensesRef(userId)
            .whereField("month", isEqualTo: month)
            .order(by: "date", descending: true)
            .getDocuments()

        return snapshot.documents.compactMap { Expense(document: $0) }
    }

    // MARK: - Recent Expenses

    func getRecentExpenses(userId: String, count: Int = 5) async throws -> [Expense] {
        let snapshot = try await expensesRef(userId)
            .order(by: "date", descending: true)
            .limit(to: count)
            .getDocuments()

        return snapshot.documents.compactMap { Expense(document: $0) }
    }

    // MARK: - Expenses in Date Range

    func getExpensesInRange(userId: String, start: Date, end: Date) async throws -> [Expense] {
        let snapshot = try await expensesRef(userId)
            .whereField("date", isGreaterThanOrEqualTo: Timestamp(date: start))
            .whereField("date", isLessThanOrEqualTo: Timestamp(date: end))
            .order(by: "date", descending: true)
            .getDocuments()

        return snapshot.documents.compactMap { Expense(document: $0) }
    }

    // MARK: - Monthly Summary

    func getMonthlySummary(userId: String, month: String) async throws -> MonthlySummary? {
        let doc = try await summariesRef(userId).document(month).getDocument()
        guard doc.exists else { return nil }
        return MonthlySummary(document: doc)
    }

    func updateMonthlySummary(userId: String, month: String) async throws {
        let expenses = try await getExpensesByMonth(userId: userId, month: month)
        let summary = MonthlySummary.from(expenses: expenses)
        try await summariesRef(userId).document(month).setData(summary.firestoreData, merge: true)
    }

    func getMultipleMonthSummaries(userId: String, months: [String]) async throws -> [String: MonthlySummary] {
        var results: [String: MonthlySummary] = [:]
        try await withThrowingTaskGroup(of: (String, MonthlySummary?).self) { group in
            for month in months {
                group.addTask {
                    let summary = try await self.getMonthlySummary(userId: userId, month: month)
                    return (month, summary)
                }
            }
            for try await (month, summary) in group {
                if let summary { results[month] = summary }
            }
        }
        return results
    }

    // MARK: - Bulk Import

    func bulkAddExpenses(userId: String, expenses: [Expense]) async throws -> Int {
        let existing = try await getRecentExpenses(userId: userId, count: 500)
        let existingFingerprints = Set(existing.compactMap(\.fingerprint))

        let batch = db.batch()
        var added = 0

        for expense in expenses {
            if let fp = expense.fingerprint, existingFingerprints.contains(fp) { continue }
            let ref = expensesRef(userId).document()
            batch.setData(expense.firestoreData, forDocument: ref)
            added += 1
        }

        if added > 0 {
            try await batch.commit()
            // Update summaries for affected months
            let months = Set(expenses.map(\.monthKey))
            for month in months {
                try await updateMonthlySummary(userId: userId, month: month)
            }
        }

        return added
    }

    // MARK: - Recurring Skip Management

    func markRecurringSkipped(userId: String, key: String) async throws {
        try await skipsRef(userId).document(key).setData(["skipped": true])
    }

    func getRecurringSkipKeys(userId: String, month: String) async throws -> Set<String> {
        let snapshot = try await skipsRef(userId)
            .getDocuments()
        return Set(snapshot.documents.map(\.documentID))
    }
}
