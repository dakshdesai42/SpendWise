import Foundation
import FirebaseFirestore

actor RecurringService {
    private let db = Firestore.firestore()

    private func recurringRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("recurringExpenses")
    }

    private func expensesRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("expenses")
    }

    // MARK: - Get Recurring Expenses

    func getRecurringExpenses(userId: String) async throws -> [RecurringBill] {
        let snapshot = try await recurringRef(userId).getDocuments()
        return snapshot.documents.compactMap { RecurringBill(document: $0) }
    }

    // MARK: - Add Recurring Expense

    func addRecurringExpense(userId: String, bill: RecurringBill) async throws -> String {
        let ref = recurringRef(userId).document()
        var data = bill.firestoreData
        data["createdAt"] = FieldValue.serverTimestamp()
        try await ref.setData(data)
        return ref.documentID
    }

    // MARK: - Update Recurring Expense

    func updateRecurringExpense(userId: String, bill: RecurringBill) async throws {
        guard let id = bill.id else { return }
        try await recurringRef(userId).document(id).updateData(bill.firestoreData)
    }

    // MARK: - Delete Recurring Expense

    func deleteRecurringExpense(userId: String, billId: String) async throws {
        try await recurringRef(userId).document(billId).delete()
        // Delete future occurrences
        try await deleteFutureOccurrences(userId: userId, recurringId: billId)
    }

    // MARK: - Toggle Active

    func toggleRecurringExpense(userId: String, billId: String, isActive: Bool) async throws {
        try await recurringRef(userId).document(billId).updateData(["isActive": isActive])
    }

    // MARK: - Auto-Post for Month

    func autoPostRecurringForMonth(userId: String, month: String) async throws {
        let bills = try await getRecurringExpenses(userId: userId)
        let activeBills = bills.filter(\.isActive)
        guard !activeBills.isEmpty else { return }

        guard let monthDate = DateHelpers.dateFromMonthKey(month) else { return }
        let calendar = Calendar.current
        let monthStart = DateHelpers.startOfMonth(monthDate)
        let monthEnd = DateHelpers.endOfMonth(monthDate)

        for bill in activeBills {
            guard let billId = bill.id else { continue }
            let occurrences = generateOccurrences(for: bill, from: monthStart, to: monthEnd)

            for occurrenceDate in occurrences {
                let occurrenceKey = "\(billId)_\(DateHelpers.dayKey(from: occurrenceDate))"

                // Check if already posted
                let existing = try await expensesRef(userId)
                    .whereField("recurringOccurrenceKey", isEqualTo: occurrenceKey)
                    .limit(to: 1)
                    .getDocuments()

                if existing.documents.isEmpty {
                    let expense = Expense(
                        amount: bill.amount,
                        amountHome: bill.amountHome,
                        exchangeRate: bill.exchangeRate,
                        category: bill.category,
                        date: occurrenceDate,
                        note: bill.note,
                        type: .expense,
                        isRecurring: true,
                        frequency: bill.frequency.rawValue,
                        recurringId: billId,
                        recurringOccurrenceKey: occurrenceKey
                    )
                    var data = expense.firestoreData
                    data["createdAt"] = FieldValue.serverTimestamp()
                    try await expensesRef(userId).document().setData(data)
                }
            }
        }
    }

    // MARK: - Generate Occurrences

    private func generateOccurrences(for bill: RecurringBill, from start: Date, to end: Date) -> [Date] {
        let calendar = Calendar.current
        guard let startDate = bill.startDate ?? bill.dueDate else { return [] }

        var occurrences: [Date] = []
        var current = startDate

        while current <= end {
            if current >= start {
                occurrences.append(current)
            }

            switch bill.frequency {
            case .daily:
                current = calendar.date(byAdding: .day, value: 1, to: current) ?? end
            case .weekly:
                current = calendar.date(byAdding: .weekOfYear, value: 1, to: current) ?? end
            case .monthly:
                current = calendar.date(byAdding: .month, value: 1, to: current) ?? end
            case .yearly:
                current = calendar.date(byAdding: .year, value: 1, to: current) ?? end
            }
        }

        return occurrences
    }

    // MARK: - Upcoming Bills

    func getUpcomingBills(userId: String, days: Int = 30) async throws -> [Expense] {
        let bills = try await getRecurringExpenses(userId: userId)
        let activeBills = bills.filter(\.isActive)
        let now = Date()
        let endDate = Calendar.current.date(byAdding: .day, value: days, to: now) ?? now

        var upcoming: [Expense] = []
        for bill in activeBills {
            let occurrences = generateOccurrences(for: bill, from: now, to: endDate)
            for date in occurrences {
                upcoming.append(Expense(
                    amount: bill.amount,
                    amountHome: bill.amountHome,
                    category: bill.category,
                    date: date,
                    note: bill.note,
                    type: .expense,
                    isRecurring: true,
                    frequency: bill.frequency.rawValue,
                    recurringId: bill.id
                ))
            }
        }

        return upcoming.sorted { $0.date < $1.date }
    }

    // MARK: - Delete Future Occurrences

    private func deleteFutureOccurrences(userId: String, recurringId: String) async throws {
        let now = Date()
        let snapshot = try await expensesRef(userId)
            .whereField("recurringId", isEqualTo: recurringId)
            .whereField("date", isGreaterThan: Timestamp(date: now))
            .getDocuments()

        let batch = db.batch()
        for doc in snapshot.documents {
            batch.deleteDocument(doc.reference)
        }
        if !snapshot.documents.isEmpty {
            try await batch.commit()
        }
    }
}
