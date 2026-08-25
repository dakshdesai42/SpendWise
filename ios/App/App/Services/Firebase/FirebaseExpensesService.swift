import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

final class FirebaseExpensesService: ExpensesService {
    private let db = Firestore.firestore()

    private func expensesRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("expenses")
    }

    private func monthlySummariesRef(_ userId: String) -> CollectionReference {
        db.collection("users").document(userId).collection("monthlySummaries")
    }

    func expenses(userId: String, month: String) async throws -> [Expense] {
        let query = expensesRef(userId)
            .whereField("month", isEqualTo: month)
            .order(by: "date", descending: true)

        // LAUNCH RESILIENCE: if the server round-trip fails (offline, flaky
        // network), serve Firestore's on-disk cache instead of throwing —
        // stale expenses beat an error screen, and the sync strip already
        // tells the truth about freshness.
        let snapshot: QuerySnapshot
        do {
            snapshot = try await query.getDocuments()
        } catch {
            guard let cached = try? await query.getDocuments(source: .cache),
                  !cached.documents.isEmpty else {
                throw error
            }
            snapshot = cached
        }

        return snapshot.documents.compactMap { Self.mapExpense(id: $0.documentID, userId: userId, data: $0.data()) }
    }

    /// The one place a Firestore expense document becomes an `Expense`.
    /// Shared by the one-shot read and the live listener so the two can
    /// never drift — before the listener existed this mapping was inline,
    /// and a second copy is exactly how a field goes missing on one path.
    static func mapExpense(id: String, userId: String, data: [String: Any]) -> Expense? {
        guard let date = FirestoreHelpers.toDate(data["date"]),
              let amount = FirestoreHelpers.toDecimal(data["amount"]) else {
            return nil
        }
        return Expense(
            id: id,
            userId: userId,
            note: data["note"] as? String ?? "",
            merchant: data["merchant"] as? String,
            merchantId: data["merchantId"] as? String,
            merchantNormalizedKey: data["merchantNormalizedKey"] as? String,
            merchantDomain: data["merchantDomain"] as? String,
            merchantIdentitySource: data["merchantIdentitySource"] as? String,
            merchantIdentityConfidence: Self.toDouble(data["merchantIdentityConfidence"]),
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
            recurringOccurrenceKey: data["recurringOccurrenceKey"] as? String,
            splitShareAmount: FirestoreHelpers.toDecimal(data["splitShareAmount"]),
            splitExpenseId: data["splitExpenseId"] as? String,
            revision: (data["revision"] as? NSNumber)?.intValue
                ?? data["revision"] as? Int
        ).withResolvedMerchantIdentity()
    }

    // MARK: - Live feed

    /// One snapshot listener over a single month. Firestore delivers the
    /// whole month on every change, so consumers replace wholesale.
    ///
    /// `includeMetadataChanges` is deliberately left off: we want server
    /// truth and locally-committed writes, not a callback for every
    /// pending-write flag flip.
    func observeExpenses(
        userId: String,
        month: String,
        onUpdate: @escaping ([Expense]) -> Void,
        onError: @escaping (String) -> Void
    ) -> LiveSubscription? {
        guard !userId.isEmpty, !month.isEmpty else { return nil }

        let registration = expensesRef(userId)
            .whereField("month", isEqualTo: month)
            .order(by: "date", descending: true)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onError("Couldn't keep expenses live: \(error.localizedDescription)")
                    return
                }
                guard let snapshot else { return }
                let expenses = snapshot.documents.compactMap {
                    Self.mapExpense(id: $0.documentID, userId: userId, data: $0.data())
                }
                onUpdate(expenses)
            }

        return ClosureLiveSubscription { registration.remove() }
    }

    func monthlySummary(userId: String, month: String) async throws -> MonthlySummary {
        do {
            let doc = try await monthlySummariesRef(userId).document(month).getDocument()
            if let data = doc.data(), let summary = Self.monthlySummary(from: data) {
                return summary
            }
        } catch {
            // Fall through to raw expenses. This keeps older builds / rules from
            // blanking the dashboard if the aggregate is temporarily unavailable.
        }

        let monthExpenses = try await expenses(userId: userId, month: month)
        // No session here, so no home currency: summarise in the month's own
        // dominant currency and let `MonthlySummary.currency` say so. The
        // caller re-expresses it with `reconciled(to:)`.
        let summary = ExpenseSummaryCalculator.summarize(
            monthExpenses,
            homeCurrency: ExpenseSummaryCalculator.dominantCurrency(of: monthExpenses) ?? "USD"
        )

        Task.detached { [weak self] in
            try? await self?.updateMonthlySummary(
                userId: userId,
                month: month,
                cachedExpenses: monthExpenses
            )
        }

        return summary
    }

    func addExpense(_ expense: Expense) async throws {
        let expense = expense.withResolvedMerchantIdentity()
        let month = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date)

        var docData: [String: Any] = [
            "amount": FirestoreHelpers.toFirestoreAmount(expense.amount, currencyCode: expense.currency),
            "category": expense.category,
            "note": expense.note,
            "date": Timestamp(date: expense.date),
            "month": month,
            "type": expense.type.rawValue,
            "currency": expense.currency,
            "isRecurring": expense.isRecurring,
            "isAvoidable": expense.isAvoidable,
            "revision": 1,
            "createdAt": FieldValue.serverTimestamp(),
        ]

        if let categoryId = expense.categoryId {
            docData["categoryId"] = categoryId
        }
        if let merchant = expense.merchant, !merchant.isEmpty {
            docData["merchant"] = merchant
        }
        addMerchantIdentityFields(from: expense, to: &docData)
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
            docData["exchangeRate"] = FirestoreHelpers.toFirestoreRate(exchangeRate)
        }
        if let share = expense.splitShareAmount {
            docData["splitShareAmount"] = FirestoreHelpers.toFirestoreAmount(share, currencyCode: expense.currency)
        }
        if let splitExpenseId = expense.splitExpenseId {
            docData["splitExpenseId"] = splitExpenseId
        }

        let document = expensesRef(expense.userId).document(expense.id)
        _ = try await db.runTransaction { transaction, errorPointer in
            let existing: DocumentSnapshot
            do {
                existing = try transaction.getDocument(document)
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
            // Stable IDs are used by at-least-once imports and app intents.
            // A retry is success-without-write, never an overwrite of edits
            // the user made after the original import.
            if existing.exists { return nil }
            transaction.setData(docData, forDocument: document)
            return nil
        }
        // The monthly summary is a denormalized aggregate used for dashboards; no caller
        // reads it back on the critical path of this mutation, so rebuild it in the
        // background to return latency to the user immediately. If it fails, the next
        // mutation will heal it.
        scheduleSummaryRebuild(userId: expense.userId, month: month)
    }

    func updateExpense(_ expense: Expense) async throws {
        try await updateExpense(expense, previousMonth: nil)
    }

    func updateExpense(_ expense: Expense, previousMonth: String?) async throws {
        let expense = expense.withResolvedMerchantIdentity()
        let month = expense.month ?? MonthKeyFormatter.monthKey(for: expense.date)
        let nextRevision = max(1, expense.resolvedRevision)
        let expectedRevision = nextRevision - 1

        var docData: [String: Any] = [
            "amount": FirestoreHelpers.toFirestoreAmount(expense.amount, currencyCode: expense.currency),
            "category": expense.category,
            "note": expense.note,
            "date": Timestamp(date: expense.date),
            "month": month,
            "type": expense.type.rawValue,
            "currency": expense.currency,
            "isRecurring": expense.isRecurring,
            "isAvoidable": expense.isAvoidable,
            "revision": nextRevision,
            "updatedAt": FieldValue.serverTimestamp(),
        ]

        // Persist optional fields (use FieldValue.delete() to clear removed values)
        docData["categoryId"] = expense.categoryId ?? FieldValue.delete()
        docData["merchant"] = (expense.merchant?.isEmpty == false ? expense.merchant : nil) ?? FieldValue.delete()
        docData["recurringId"] = expense.recurringId ?? FieldValue.delete()
        docData["recurringOccurrenceKey"] = expense.recurringOccurrenceKey ?? FieldValue.delete()
        docData["amountHome"] = expense.amountHome.map { FirestoreHelpers.toFirestoreNumber($0) } ?? FieldValue.delete()
        docData["exchangeRate"] = expense.exchangeRate.map { FirestoreHelpers.toFirestoreRate($0) } ?? FieldValue.delete()
        docData["merchantId"] = expense.merchantId ?? FieldValue.delete()
        docData["merchantNormalizedKey"] = expense.merchantNormalizedKey ?? FieldValue.delete()
        docData["merchantDomain"] = expense.merchantDomain ?? FieldValue.delete()
        docData["merchantIdentitySource"] = expense.merchantIdentitySource ?? FieldValue.delete()
        docData["merchantIdentityConfidence"] = expense.merchantIdentityConfidence ?? FieldValue.delete()
        docData["splitShareAmount"] = expense.splitShareAmount.map { FirestoreHelpers.toFirestoreAmount($0, currencyCode: expense.currency) } ?? FieldValue.delete()
        docData["splitExpenseId"] = expense.splitExpenseId ?? FieldValue.delete()

        let document = expensesRef(expense.userId).document(expense.id)
        do {
            _ = try await db.runTransaction { transaction, errorPointer in
                let snapshot: DocumentSnapshot
                do {
                    snapshot = try transaction.getDocument(document)
                } catch {
                    errorPointer?.pointee = error as NSError
                    return nil
                }

                guard snapshot.exists else {
                    errorPointer?.pointee = NSError(
                        domain: Self.expenseConflictErrorDomain,
                        code: 404,
                        userInfo: [
                            "expectedRevision": expectedRevision,
                            "currentRevision": -1,
                            NSLocalizedDescriptionKey: "This expense no longer exists.",
                        ]
                    )
                    return nil
                }

                let data = snapshot.data() ?? [:]
                let currentRevision = (data["revision"] as? NSNumber)?.intValue
                    ?? data["revision"] as? Int
                    ?? 0
                guard currentRevision == expectedRevision else {
                    errorPointer?.pointee = NSError(
                        domain: Self.expenseConflictErrorDomain,
                        code: 409,
                        userInfo: [
                            "expectedRevision": expectedRevision,
                            "currentRevision": currentRevision,
                            NSLocalizedDescriptionKey: "This expense changed on another device.",
                        ]
                    )
                    return nil
                }

                transaction.updateData(docData, forDocument: document)
                return nil
            }
        } catch let error as NSError where error.domain == Self.expenseConflictErrorDomain {
            throw ExpenseEditConflictError(
                expectedRevision: error.userInfo["expectedRevision"] as? Int ?? expectedRevision,
                currentRevision: error.userInfo["currentRevision"] as? Int ?? -1
            )
        }

        scheduleSummaryRebuild(userId: expense.userId, month: month)
        if let previousMonth,
           !previousMonth.isEmpty,
           previousMonth != month {
            scheduleSummaryRebuild(userId: expense.userId, month: previousMonth)
        }
    }

    func deleteExpense(userId: String, expenseId: String, month: String) async throws {
        try await expensesRef(userId).document(expenseId).delete()
        scheduleSummaryRebuild(userId: userId, month: month)
    }

    /// Fire-and-forget rebuild of the monthly summary. Coalesces rapid-fire mutations on the
    /// same (user, month) by cancelling any pending rebuild and scheduling a fresh one.
    private func scheduleSummaryRebuild(userId: String, month: String) {
        Self.summaryRebuildQueue.async {
            let key = "\(userId)|\(month)"
            Self.pendingSummaryTasks[key]?.cancel()
            let task = Task.detached { [weak self] in
                // Small coalescing delay so a burst of mutations collapses into one rebuild.
                try? await Task.sleep(nanoseconds: 150_000_000)
                if Task.isCancelled { return }
                do {
                    try await self?.updateMonthlySummary(userId: userId, month: month)
                } catch {
                    // Summary is eventually-consistent; next mutation will retry.
                }
            }
            Self.pendingSummaryTasks[key] = task
        }
    }

    /// Serializes access to `pendingSummaryTasks` so cancellation is race-free.
    private static let summaryRebuildQueue = DispatchQueue(label: "FirebaseExpensesService.summaryRebuild")
    nonisolated(unsafe) private static var pendingSummaryTasks: [String: Task<Void, Never>] = [:]
    private static let expenseConflictErrorDomain = "SpendWise.ExpenseEditConflict"

    private static func toDouble(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        if let double = value as? Double {
            return double
        }
        if let int = value as? Int {
            return Double(int)
        }
        return nil
    }

    private static func toInt(_ value: Any?) -> Int {
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let int = value as? Int {
            return int
        }
        if let int64 = value as? Int64 {
            return Int(int64)
        }
        if let double = value as? Double {
            return Int(double)
        }
        return 0
    }

    private static func monthlySummary(from data: [String: Any]) -> MonthlySummary? {
        guard let totalSpent = FirestoreHelpers.toDecimal(data["totalSpent"]) else {
            return nil
        }

        var categoryTotals: [String: Decimal] = [:]
        if let rawTotals = data["categoryTotals"] as? [String: Any] {
            for (category, rawAmount) in rawTotals {
                if let amount = FirestoreHelpers.toDecimal(rawAmount) {
                    categoryTotals[category] = amount
                }
            }
        }

        // Aggregates written before the multicurrency fields existed have
        // neither `currency` nor `totalsByCurrency`. They decode as a plain
        // single-currency summary, which is what they were, and the next
        // write refreshes them.
        var totalsByCurrency: [String: Decimal] = [:]
        if let raw = data["totalsByCurrency"] as? [String: Any] {
            for (code, value) in raw {
                if let amount = FirestoreHelpers.toDecimal(value) {
                    totalsByCurrency[code] = amount
                }
            }
        }

        return MonthlySummary(
            categoryTotals: categoryTotals,
            totalSpent: totalSpent,
            totalSpentHome: FirestoreHelpers.toDecimal(data["totalSpentHome"]) ?? totalSpent,
            totalIncome: FirestoreHelpers.toDecimal(data["totalIncome"]) ?? .zero,
            transactionCount: toInt(data["transactionCount"]),
            currency: (data["currency"] as? String) ?? "USD",
            totalsByCurrency: totalsByCurrency
        )
    }

    private func addMerchantIdentityFields(from expense: Expense, to docData: inout [String: Any]) {
        if let merchantId = expense.merchantId {
            docData["merchantId"] = merchantId
        }
        if let normalizedKey = expense.merchantNormalizedKey {
            docData["merchantNormalizedKey"] = normalizedKey
        }
        if let domain = expense.merchantDomain {
            docData["merchantDomain"] = domain
        }
        if let source = expense.merchantIdentitySource {
            docData["merchantIdentitySource"] = source
        }
        if let confidence = expense.merchantIdentityConfidence {
            docData["merchantIdentityConfidence"] = confidence
        }
    }

    /// Updates the monthly summary. Pass `cachedExpenses` to skip refetching from Firestore.
    func updateMonthlySummary(userId: String, month: String, cachedExpenses: [Expense]? = nil) async throws {
        let allExpenses: [Expense]
        if let cached = cachedExpenses {
            allExpenses = cached
        } else {
            allExpenses = try await expenses(userId: userId, month: month)
        }
        // ONE IMPLEMENTATION OF THE CURRENCY RULE. This aggregate feeds
        // Home's six-month trends chart, and it used to do its own raw
        // summing — the same "add unlike currencies together" bug the live
        // calculators had, in a second place where nobody would think to
        // look. It now goes through `ExpenseSummaryCalculator`, so there is
        // exactly one place that decides how a month is totalled.
        //
        // The home currency isn't known here (this is a data service, not a
        // session), which is safe because of the calculator's rule: a
        // single-currency month is exact regardless of the parameter. For a
        // mixed month the per-currency breakdown is persisted alongside the
        // headline so the reader can present it honestly rather than trust a
        // single number.
        // THE AGGREGATE'S CURRENCY IS THE MONTH'S, NOT AN ASSUMED "USD".
        //
        // This used to take the calculator's old `homeCurrency = "USD"`
        // default. Since anything that cannot be converted into the home
        // currency is deliberately excluded from the headline, a user whose
        // money is in rupees had their entire month excluded from a dollar
        // total, and this document stored `totalSpent: 0`. Home's six-month
        // trend chart reads these documents, so it drew a flat zero line for
        // every non-USD user.
        //
        // A data service cannot know the viewer's home currency. It CAN state
        // honestly which currency it summarised in, which is what `currency`
        // below is for — and for the overwhelmingly common single-currency
        // month that answer is exact.
        let summary = ExpenseSummaryCalculator.summarize(
            allExpenses,
            homeCurrency: ExpenseSummaryCalculator.dominantCurrency(of: allExpenses) ?? "USD"
        )

        var categoryTotals: [String: Double] = [:]
        for (key, value) in summary.categoryTotals {
            categoryTotals[key] = FirestoreHelpers.toFirestoreNumber(value)
        }
        var totalsByCurrency: [String: Double] = [:]
        for (code, value) in summary.totalsByCurrency {
            totalsByCurrency[code] = FirestoreHelpers.toFirestoreAmount(value, currencyCode: code)
        }

        let summaryRef = monthlySummariesRef(userId).document(month)

        try await summaryRef.setData([
            "totalSpent": FirestoreHelpers.toFirestoreNumber(summary.totalSpent),
            "totalSpentHome": FirestoreHelpers.toFirestoreNumber(summary.totalSpent),
            "totalIncome": FirestoreHelpers.toFirestoreNumber(summary.totalIncome),
            "categoryTotals": categoryTotals,
            "currency": summary.currency,
            "totalsByCurrency": totalsByCurrency,
            "transactionCount": summary.transactionCount,
            "updatedAt": FieldValue.serverTimestamp(),
        ], merge: true)
    }
}
