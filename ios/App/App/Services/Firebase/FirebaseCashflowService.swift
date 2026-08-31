import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

/// Syncs the personal cashflow profile (payday + expected items) through
/// Firestore so it belongs to the ACCOUNT: private to its owner via rules,
/// and following the user to any device they sign in on.
///
/// Document: users/{uid}/settings/cashflow
final class FirebaseCashflowService: CashflowSyncService {
    private var document: (String) -> DocumentReference {
        { userId in
            Firestore.firestore()
                .collection("users").document(userId)
                .collection("settings").document("cashflow")
        }
    }

    func load(userId: String) async throws -> CashflowProfile? {
        let snapshot = try await document(userId).getDocument()
        guard let data = snapshot.data() else { return nil }

        var items: [ExpectedCashflowItem] = []
        if let rawItems = data["expectedItems"] as? [[String: Any]] {
            for raw in rawItems {
                guard let id = raw["id"] as? String,
                      let name = raw["name"] as? String,
                      let amount = FirestoreHelpers.toDecimal(raw["amount"]),
                      let date = FirestoreHelpers.toDate(raw["date"]) else { continue }
                items.append(ExpectedCashflowItem(
                    id: id,
                    name: name,
                    amount: amount,
                    date: date,
                    isIncome: raw["isIncome"] as? Bool ?? false
                ))
            }
        }

        var streams: [IncomeStream]?
        if let rawStreams = data["incomeStreams"] as? [[String: Any]] {
            streams = rawStreams.compactMap { raw -> IncomeStream? in
                guard let id = raw["id"] as? String,
                      let name = raw["name"] as? String,
                      let kind = raw["cadence"] as? String,
                      let value = raw["cadenceValue"] as? Int else { return nil }
                let cadence: IncomeStream.Cadence
                switch kind {
                case "monthly": cadence = .monthly(day: value)
                case "weekly": cadence = .weekly(weekday: value)
                default: return nil
                }
                return IncomeStream(
                    id: id,
                    name: name,
                    amount: FirestoreHelpers.toDecimal(raw["amount"]),
                    cadence: cadence
                )
            }
        }

        return CashflowProfile(
            paydayDay: data["paydayDay"] as? Int,
            expectedItems: items,
            incomeStreams: streams,
            updatedAt: FirestoreHelpers.toDate(data["updatedAt"])
        )
    }

    func save(_ profile: CashflowProfile, userId: String) async throws {
        var payload: [String: Any] = [
            "expectedItems": profile.expectedItems.map { item -> [String: Any] in
                [
                    "id": item.id,
                    "name": item.name,
                    "amount": NSDecimalNumber(decimal: item.amount).doubleValue,
                    "date": Timestamp(date: item.date),
                    "isIncome": item.isIncome
                ]
            }
        ]
        if let payday = profile.paydayDay {
            payload["paydayDay"] = payday
        } else {
            payload["paydayDay"] = FieldValue.delete()
        }
        if let streams = profile.incomeStreams {
            payload["incomeStreams"] = streams.map { stream -> [String: Any] in
                var raw: [String: Any] = ["id": stream.id, "name": stream.name]
                switch stream.cadence {
                case .monthly(let day):
                    raw["cadence"] = "monthly"
                    raw["cadenceValue"] = day
                case .weekly(let weekday):
                    raw["cadence"] = "weekly"
                    raw["cadenceValue"] = weekday
                }
                if let amount = stream.amount {
                    raw["amount"] = NSDecimalNumber(decimal: amount).doubleValue
                }
                return raw
            }
        }
        if let updatedAt = profile.updatedAt {
            payload["updatedAt"] = Timestamp(date: updatedAt)
        }

        try await document(userId).setData(payload, merge: true)
    }
}
