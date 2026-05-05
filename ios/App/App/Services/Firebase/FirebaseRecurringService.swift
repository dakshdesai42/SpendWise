import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseRecurringService: RecurringService, RecurringSkipService {
    private let db = Firestore.firestore()

    private func recurringRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("recurringExpenses")
    }

    private func skipsRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("recurringSkips")
    }

    func recurringRules(userId: String) async throws -> [RecurringRule] {
        let snapshot = try await recurringRef(userId)
            .order(by: "createdAt", descending: true)
            .getDocuments()

        return snapshot.documents.compactMap { doc -> RecurringRule? in
            let data = doc.data()
            guard let amount = FirestoreHelpers.toDecimal(data["amount"]),
                  let startDate = FirestoreHelpers.toDate(data["startDate"]) else {
                return nil
            }

            let frequencyRaw = data["frequency"] as? String ?? "monthly"
            let frequency = RecurringFrequency(rawValue: frequencyRaw) ?? .monthly

            return RecurringRule(
                id: doc.documentID,
                userId: userId,
                note: data["note"] as? String ?? "",
                amount: amount,
                category: data["category"] as? String ?? "other",
                categoryId: data["categoryId"] as? String,
                currency: data["currency"] as? String ?? "USD",
                frequency: frequency,
                startDate: startDate,
                isActive: isRuleActive(data["isActive"]),
                createdAt: FirestoreHelpers.toDate(data["createdAt"])
            )
        }
    }

    func autoPost(userId: String, month: String) async throws {
        let rules = try await recurringRules(userId: userId)
        let activeRules = rules.filter { $0.isActive }
        guard !activeRules.isEmpty else { return }

        let expensesService = FirebaseExpensesService()
        let monthExpenses = try await expensesService.expenses(userId: userId, month: month)
        let existingKeys = Set(monthExpenses.compactMap { $0.recurringOccurrenceKey })

        let skipsSnapshot = try await skipsRef(userId)
            .whereField("month", isEqualTo: month)
            .getDocuments()
        let skippedKeys = Set(skipsSnapshot.documents.compactMap {
            $0.data()["recurringOccurrenceKey"] as? String
        })

        let calendar = Calendar.current
        let calculator = UpcomingBillsCalculator(calendar: calendar)

        guard let monthStart = MonthKeyNavigator.date(from: month, calendar: calendar),
              let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: monthStart),
              let monthEnd = calendar.date(byAdding: .day, value: -1, to: nextMonthStart),
              let span = calendar.dateComponents([.day], from: monthStart, to: monthEnd).day
        else { return }

        let cutoff = min(Date(), monthEnd)
        let upcoming = calculator.calculate(
            rules: activeRules,
            from: monthStart,
            daysAhead: max(span, 0),
            skippedOccurrenceKeys: skippedKeys
        )

        let expensesRef = db.collection("users").document(userId).collection("expenses")

        for bill in upcoming {
            guard bill.dueDate <= cutoff else { continue }
            let billMonth = MonthKeyFormatter.monthKey(for: bill.dueDate, calendar: calendar)
            guard billMonth == month else { continue }

            let occurrenceKey = "\(bill.recurringRuleId):\(DayKeyFormatter.dayKey(for: bill.dueDate, calendar: calendar))"
            guard !existingKeys.contains(occurrenceKey), !skippedKeys.contains(occurrenceKey) else { continue }

            let docId = "rec_\(bill.recurringRuleId)_\(DayKeyFormatter.dayKey(for: bill.dueDate, calendar: calendar))"
            let docRef = expensesRef.document(docId)

            _ = try await db.runTransaction { tx, errorPointer in
                let existing: DocumentSnapshot
                do {
                    existing = try tx.getDocument(docRef)
                } catch {
                    errorPointer?.pointee = error as NSError
                    return nil
                }
                if existing.exists { return nil }

                var docData: [String: Any] = [
                    "amount": FirestoreHelpers.toFirestoreNumber(bill.amount),
                    "category": bill.category,
                    "note": bill.note,
                    "date": Timestamp(date: bill.dueDate),
                    "month": month,
                    "type": "expense",
                    "currency": bill.currency,
                    "isRecurring": true,
                    "recurringId": bill.recurringRuleId,
                    "recurringOccurrenceKey": occurrenceKey,
                    "createdAt": FieldValue.serverTimestamp(),
                ]
                if let catId = bill.categoryId {
                    docData["categoryId"] = catId
                }
                tx.setData(docData, forDocument: docRef)

                return nil
            }
        }
    }

    func markOccurrencePaid(userId: String, bill: UpcomingBill, customAmount: Decimal? = nil) async throws {
        let calendar = Calendar.current
        let month = MonthKeyFormatter.monthKey(for: bill.dueDate, calendar: calendar)
        let dayKey = DayKeyFormatter.dayKey(for: bill.dueDate, calendar: calendar)
        let occurrenceKey = "\(bill.recurringRuleId):\(dayKey)"
        let expensesRef = db.collection("users").document(userId).collection("expenses")
        let docId = "rec_\(bill.recurringRuleId)_\(dayKey)"
        let docRef = expensesRef.document(docId)
        let paidAmount = customAmount ?? bill.amount

        _ = try await db.runTransaction { tx, errorPointer in
            let existing: DocumentSnapshot
            do {
                existing = try tx.getDocument(docRef)
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
            if existing.exists { return nil }

            var docData: [String: Any] = [
                "amount": FirestoreHelpers.toFirestoreNumber(paidAmount),
                "category": bill.category,
                "note": bill.note,
                "date": Timestamp(date: bill.dueDate),
                "month": month,
                "type": "expense",
                "currency": bill.currency,
                "isRecurring": true,
                "recurringId": bill.recurringRuleId,
                "recurringOccurrenceKey": occurrenceKey,
                "createdAt": FieldValue.serverTimestamp(),
            ]
            if let catId = bill.categoryId {
                docData["categoryId"] = catId
            }
            tx.setData(docData, forDocument: docRef)

            return nil
        }

        let skipDocId = "\(bill.recurringRuleId)_\(dayKey)"
        try await skipsRef(userId).document(skipDocId).setData([
            "recurringId": bill.recurringRuleId,
            "recurringOccurrenceKey": occurrenceKey,
            "month": month,
            "date": Timestamp(date: bill.dueDate),
            "reason": "paid",
            "createdAt": FieldValue.serverTimestamp(),
        ], merge: true)

        try await FirebaseExpensesService().updateMonthlySummary(userId: userId, month: month)
    }

    func skipOccurrence(userId: String, recurringRuleId: String, dueDate: Date) async throws {
        let calendar = Calendar.current
        let month = MonthKeyFormatter.monthKey(for: dueDate, calendar: calendar)
        let dayKey = DayKeyFormatter.dayKey(for: dueDate, calendar: calendar)
        let occurrenceKey = "\(recurringRuleId):\(dayKey)"

        let skipDocId = "\(recurringRuleId)_\(dayKey)"
        try await skipsRef(userId).document(skipDocId).setData([
            "recurringId": recurringRuleId,
            "recurringOccurrenceKey": occurrenceKey,
            "month": month,
            "date": Timestamp(date: dueDate),
            "createdAt": FieldValue.serverTimestamp(),
        ], merge: true)

        let expensesRef = db.collection("users").document(userId).collection("expenses")
        let existing = try await expensesRef
            .whereField("recurringOccurrenceKey", isEqualTo: occurrenceKey)
            .getDocuments()

        var deletedAny = false
        for doc in existing.documents {
            deletedAny = true
            try await doc.reference.delete()
        }

        if deletedAny {
            try await FirebaseExpensesService().updateMonthlySummary(userId: userId, month: month)
        }
    }

    func createRecurringRule(userId: String, rule: RecurringRule) async throws {
        let docId = rule.id.isEmpty ? UUID().uuidString : rule.id
        var data: [String: Any] = [
            "note": rule.note,
            "amount": FirestoreHelpers.toFirestoreNumber(rule.amount),
            "category": rule.category,
            "currency": rule.currency,
            "frequency": rule.frequency.rawValue,
            "startDate": Timestamp(date: rule.startDate),
            "isActive": rule.isActive,
            "createdAt": FieldValue.serverTimestamp()
        ]
        if let catId = rule.categoryId {
            data["categoryId"] = catId
        }
        try await recurringRef(userId).document(docId).setData(data)
    }

    func updateRecurringRule(userId: String, rule: RecurringRule) async throws {
        var data: [String: Any] = [
            "note": rule.note,
            "amount": FirestoreHelpers.toFirestoreNumber(rule.amount),
            "category": rule.category,
            "currency": rule.currency,
            "frequency": rule.frequency.rawValue,
            "startDate": Timestamp(date: rule.startDate),
            "isActive": rule.isActive
        ]
        if let catId = rule.categoryId {
            data["categoryId"] = catId
        }
        try await recurringRef(userId).document(rule.id).updateData(data)
    }

    func setRecurringRuleActive(userId: String, ruleId: String, isActive: Bool) async throws {
        try await recurringRef(userId).document(ruleId).updateData([
            "isActive": isActive
        ])
    }

    func deleteRecurringRule(userId: String, ruleId: String) async throws {
        let now = Date()
        let expensesRef = db.collection("users").document(userId).collection("expenses")

        let snapshot = try await expensesRef
            .whereField("recurringId", isEqualTo: ruleId)
            .getDocuments()

        for doc in snapshot.documents {
            if let date = FirestoreHelpers.toDate(doc.data()["date"]), date >= now {
                try await doc.reference.delete()
            }
        }

        try await recurringRef(userId).document(ruleId).delete()

        let skipsSnapshot = try await skipsRef(userId)
            .whereField("recurringId", isEqualTo: ruleId)
            .getDocuments()
        for doc in skipsSnapshot.documents {
            try await doc.reference.delete()
        }
    }

    func skippedOccurrenceKeys(userId: String, from startDate: Date, daysAhead: Int) async throws -> Set<String> {
        let calendar = Calendar.current
        var months: Set<String> = []
        var cursor = startDate
        let endDate = calendar.date(byAdding: .day, value: daysAhead, to: startDate) ?? startDate

        while cursor <= endDate {
            months.insert(MonthKeyFormatter.monthKey(for: cursor, calendar: calendar))
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else { break }
            cursor = next
        }

        var keys: Set<String> = []
        for month in months {
            let snapshot = try await skipsRef(userId)
                .whereField("month", isEqualTo: month)
                .getDocuments()
            for doc in snapshot.documents {
                if let key = doc.data()["recurringOccurrenceKey"] as? String {
                    keys.insert(key)
                }
            }
        }

        return keys
    }

    private func isRuleActive(_ value: Any?) -> Bool {
        if let bool = value as? Bool { return bool }
        if value is NSNull { return false }
        if value == nil { return true }
        if let num = value as? NSNumber { return num.boolValue }
        return true
    }
}
