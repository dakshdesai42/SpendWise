import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

/// One-time migration that copies the normalized merchant name from the `note` field
/// into the `merchant` field for all expenses that don't already have a merchant set.
enum MerchantMigration {
    private static let hasRunKey = "MerchantMigration_v1_completed"
    private static let identityHasRunKey = "MerchantIdentityMigration_v2_completed"

    static var hasAlreadyRun: Bool {
        UserDefaults.standard.bool(forKey: hasRunKey)
        && UserDefaults.standard.bool(forKey: identityHasRunKey)
    }

    /// Runs the migration for the given user. Skips expenses that already have a merchant.
    /// Uses batched writes to minimize Firestore round-trips.
    static func runIfNeeded(userId: String) async {
        guard !userId.isEmpty else { return }
        await runMerchantNameMigrationIfNeeded(userId: userId)
        await runMerchantIdentityMigrationIfNeeded(userId: userId)
    }

    private static func runMerchantNameMigrationIfNeeded(userId: String) async {
        guard !UserDefaults.standard.bool(forKey: hasRunKey) else { return }

        let db = Firestore.firestore()
        let expensesRef = db.collection("users").document(userId).collection("expenses")

        do {
            // Fetch all expenses for this user (no month filter)
            let snapshot = try await expensesRef.getDocuments()

            var updateCount = 0
            let batchSize = 400 // Firestore limit is 500 per batch
            var batch = db.batch()
            var batchCount = 0

            for doc in snapshot.documents {
                let data = doc.data()

                // Skip if merchant is already set
                let existingMerchant = data["merchant"] as? String ?? ""
                if !existingMerchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    continue
                }

                let note = data["note"] as? String ?? ""
                let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedNote.isEmpty else { continue }

                let category = data["category"] as? String ?? "other"
                let typeRaw = data["type"] as? String ?? "expense"
                let entryType: EntryType = typeRaw == "income" ? .income : .expense

                let merchantName = MerchantNormalizer.normalizedDisplayName(
                    from: trimmedNote,
                    category: category,
                    type: entryType
                )

                // Only write if the normalizer produced something different from the category fallback
                let categoryLabel = CategoryIcon.info(for: category).label
                guard merchantName != categoryLabel else { continue }

                batch.updateData([
                    "merchant": merchantName,
                    "revision": FieldValue.increment(Int64(1)),
                ], forDocument: doc.reference)
                batchCount += 1
                updateCount += 1

                if batchCount >= batchSize {
                    try await batch.commit()
                    batch = db.batch()
                    batchCount = 0
                }
            }

            // Commit remaining
            if batchCount > 0 {
                try await batch.commit()
            }

            UserDefaults.standard.set(true, forKey: hasRunKey)
            #if DEBUG
            print("[MerchantMigration] Completed — updated \(updateCount) expenses")
            #endif
        } catch {
            CrashReporter.shared.record(error, context: "migration.normalize_merchant_field")
            #if DEBUG
            print("[MerchantMigration] Failed: \(error.localizedDescription)")
            #endif
            // Don't mark as completed so it retries next launch
        }
    }

    private static func runMerchantIdentityMigrationIfNeeded(userId: String) async {
        guard !UserDefaults.standard.bool(forKey: identityHasRunKey) else { return }

        let db = Firestore.firestore()
        let expensesRef = db.collection("users").document(userId).collection("expenses")

        do {
            let snapshot = try await expensesRef.getDocuments()

            var updateCount = 0
            let batchSize = 400
            var batch = db.batch()
            var batchCount = 0

            for doc in snapshot.documents {
                let data = doc.data()
                let existingId = data["merchantId"] as? String ?? ""
                if !existingId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    continue
                }

                let category = data["category"] as? String ?? "other"
                let typeRaw = data["type"] as? String ?? "expense"
                let entryType: EntryType = typeRaw == "income" ? .income : .expense
                let merchant = data["merchant"] as? String ?? ""
                let note = data["note"] as? String ?? ""

                let identity: MerchantIdentity
                if let resolved = MerchantIdentityResolver.identity(
                    forMerchant: merchant,
                    category: category,
                    type: entryType
                ) {
                    identity = resolved
                } else {
                    identity = MerchantIdentityResolver.identity(
                        fromRawNote: note,
                        category: category,
                        type: entryType
                    )
                }

                guard identity.source != .fallback else { continue }

                var update: [String: Any] = [
                    "merchant": identity.displayName,
                    "merchantId": identity.id,
                    "merchantNormalizedKey": identity.normalizedKey,
                    "merchantIdentitySource": identity.source.rawValue,
                    "merchantIdentityConfidence": identity.confidence,
                    "revision": FieldValue.increment(Int64(1)),
                ]
                update["merchantDomain"] = identity.domain ?? FieldValue.delete()

                batch.updateData(update, forDocument: doc.reference)
                batchCount += 1
                updateCount += 1

                if batchCount >= batchSize {
                    try await batch.commit()
                    batch = db.batch()
                    batchCount = 0
                }
            }

            if batchCount > 0 {
                try await batch.commit()
            }

            UserDefaults.standard.set(true, forKey: identityHasRunKey)
            #if DEBUG
            print("[MerchantIdentityMigration] Completed — updated \(updateCount) expenses")
            #endif
        } catch {
            CrashReporter.shared.record(error, context: "migration.persist_merchant_identity")
            #if DEBUG
            print("[MerchantIdentityMigration] Failed: \(error.localizedDescription)")
            #endif
        }
    }
}
