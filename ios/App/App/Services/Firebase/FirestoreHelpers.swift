import Foundation
import FirebaseFirestore
import SpendWiseNativeCore

enum FirestoreHelpers {
    static func toDate(_ value: Any?) -> Date? {
        if let ts = value as? Timestamp {
            return ts.dateValue()
        }
        if let str = value as? String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.date(from: str)
        }
        return nil
    }

    /// Converts a Firestore value to Decimal, rounded to 2 decimal places
    /// to avoid IEEE 754 floating-point artifacts (e.g. 23 → 23.0000001).
    static func toDecimal(_ value: Any?) -> Decimal? {
        let raw: Decimal?
        if let num = value as? NSNumber {
            raw = num.decimalValue
        } else if let dbl = value as? Double {
            raw = Decimal(dbl)
        } else if let int = value as? Int {
            raw = Decimal(int)
        } else if let int64 = value as? Int64 {
            raw = Decimal(int64)
        } else {
            raw = nil
        }
        guard let value = raw else { return nil }
        return roundToTwo(value)
    }

    static func toFirestoreNumber(_ decimal: Decimal) -> Double {
        NSDecimalNumber(decimal: roundToTwo(decimal)).doubleValue
    }

    /// Rounds a Decimal to 2 decimal places using standard (half-up) rounding.
    private static func roundToTwo(_ value: Decimal) -> Decimal {
        var result = Decimal()
        var mutable = value
        NSDecimalRound(&result, &mutable, 2, .plain)
        return result
    }

    static func toEntryType(_ value: Any?) -> EntryType {
        if let str = value as? String, str.lowercased() == "income" {
            return .income
        }
        return .expense
    }
}

// MARK: - SplitLinkReconciler
//
// Personal↔Split bridge lifecycle. When a split record is edited or deleted,
// any personal expense linked to it must update its stored share or unlink.
enum SplitLinkReconciler {
    static func reconcile(splitExpenseId: String, userId: String, newShare: Decimal?) async {
        guard !splitExpenseId.isEmpty, !userId.isEmpty else { return }
        let db = Firestore.firestore()
        let expensesRef = db.collection("users").document(userId).collection("expenses")

        guard let snapshot = try? await expensesRef
            .whereField("splitExpenseId", isEqualTo: splitExpenseId)
            .getDocuments(),
              !snapshot.documents.isEmpty
        else { return }

        var touchedMonths = Set<String>()
        for document in snapshot.documents {
            var update: [String: Any] = [:]
            if let newShare {
                update["splitShareAmount"] = FirestoreHelpers.toFirestoreNumber(newShare)
            } else {
                update["splitShareAmount"] = FieldValue.delete()
                update["splitExpenseId"] = FieldValue.delete()
            }

            do {
                try await document.reference.updateData(update)
                if let month = document.data()["month"] as? String {
                    touchedMonths.insert(month)
                }
            } catch {
                CrashReporter.shared.record(error, context: "split_link.reconcile")
            }
        }

        let service = FirebaseExpensesService()
        for month in touchedMonths {
            try? await service.updateMonthlySummary(userId: userId, month: month)
        }
    }
}

// MARK: - FirebaseSplitService
//
// Backs the native Split feature with the SAME collections the web app's
// Split page uses (`splitExpenses`, `settlements`, `users/{uid}/friends`),
// so balances stay consistent across platforms. Lives in this file to avoid
// an Xcode project-file edit; move to its own file when convenient.

private final class FirebaseSplitRealtimeSubscription: SplitRealtimeSubscription, @unchecked Sendable {
    private let lock = NSLock()
    private var registrations: [ListenerRegistration]

    init(_ registrations: [ListenerRegistration]) {
        self.registrations = registrations
    }

    func cancel() {
        lock.lock()
        let active = registrations
        registrations = []
        lock.unlock()
        active.forEach { $0.remove() }
    }

    deinit {
        cancel()
    }
}

private final class FirebaseSplitRealtimeBuffer: @unchecked Sendable {
    private let groupId: String
    private let queue: DispatchQueue
    private let onUpdate: (SplitGroupRealtimeSnapshot) -> Void
    private let onError: (String) -> Void

    private var groupLoaded = false
    private var expensesLoaded = false
    private var settlementsLoaded = false
    private var liveGroup: SplitGroup?
    private var liveExpenses: [SplitExpense] = []
    private var liveSettlements: [SplitSettlement] = []

    init(
        groupId: String,
        onUpdate: @escaping (SplitGroupRealtimeSnapshot) -> Void,
        onError: @escaping (String) -> Void
    ) {
        self.groupId = groupId
        self.queue = DispatchQueue(label: "SpendWise.split.groupRealtime.\(groupId)")
        self.onUpdate = onUpdate
        self.onError = onError
    }

    func fail(_ message: String) {
        onError(message)
    }

    func updateGroup(_ group: SplitGroup?) {
        queue.async {
            self.groupLoaded = true
            self.liveGroup = group
            self.emitIfReady()
        }
    }

    func updateExpenses(_ expenses: [SplitExpense]) {
        queue.async {
            self.expensesLoaded = true
            self.liveExpenses = expenses
                .filter { $0.groupId == self.groupId }
                .sorted { $0.createdAt > $1.createdAt }
            self.emitIfReady()
        }
    }

    func updateSettlements(_ settlements: [SplitSettlement]) {
        queue.async {
            self.settlementsLoaded = true
            self.liveSettlements = settlements.sorted { $0.createdAt > $1.createdAt }
            self.emitIfReady()
        }
    }

    private func emitIfReady() {
        guard groupLoaded, expensesLoaded, settlementsLoaded else { return }
        onUpdate(SplitGroupRealtimeSnapshot(
            group: liveGroup,
            expenses: liveExpenses,
            settlements: liveSettlements
        ))
    }
}

final class FirebaseSplitService: SplitService, @unchecked Sendable {
    private let db = Firestore.firestore()

    private struct SplitUserSnapshot {
        let uid: String
        let displayName: String
        let email: String
        let photoURL: String?
    }

    func observeGroupActivity(
        userId: String,
        groupId: String,
        onUpdate: @escaping (SplitGroupRealtimeSnapshot) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription? {
        guard !userId.isEmpty, !groupId.isEmpty else { return nil }
        let buffer = FirebaseSplitRealtimeBuffer(groupId: groupId, onUpdate: onUpdate, onError: onError)

        let groupListener = db.collection("splitGroups").document(groupId)
            .addSnapshotListener { snapshot, error in
                if let error {
                    buffer.fail("Couldn't keep this group live: \(error.localizedDescription)")
                    return
                }
                let group = snapshot.flatMap { snapshot -> SplitGroup? in
                    guard snapshot.exists, let data = snapshot.data() else { return nil }
                    return Self.mapGroup(id: snapshot.documentID, data: data)
                }
                buffer.updateGroup(group)
            }

        // Current rules scope split expense reads to participants, not all
        // group members. Listen to this user's visible split expenses and keep
        // only this group's docs in the live feed.
        let expensesListener = db.collection("splitExpenses")
            .whereField("participants", arrayContains: userId)
            .addSnapshotListener { snapshot, error in
                if let error {
                    buffer.fail("Couldn't keep group expenses live: \(error.localizedDescription)")
                    return
                }
                let expenses = snapshot?.documents
                    .compactMap { Self.mapSplitExpense(id: $0.documentID, data: $0.data()) } ?? []
                buffer.updateExpenses(expenses)
            }

        // Group settlements are readable by every group member.
        let settlementsListener = db.collection("settlements")
            .whereField("groupId", isEqualTo: groupId)
            .addSnapshotListener { snapshot, error in
                if let error {
                    buffer.fail("Couldn't keep group settlements live: \(error.localizedDescription)")
                    return
                }
                let settlements = snapshot?.documents
                    .compactMap { Self.mapSettlement(id: $0.documentID, data: $0.data()) } ?? []
                buffer.updateSettlements(settlements)
            }

        return FirebaseSplitRealtimeSubscription([
            groupListener,
            expensesListener,
            settlementsListener,
        ])
    }

    // MARK: Friends

    func friends(userId: String) async throws -> [SplitFriend] {
        let snapshot = try await db.collection("users").document(userId)
            .collection("friends").getDocuments()
        var edges = snapshot.documents.map { doc -> SplitFriend in
            let data = doc.data()
            // Edges written before requests existed have no status → they
            // were instant adds, treat as accepted.
            let status = FriendStatus(rawValue: data["status"] as? String ?? "") ?? .accepted
            return SplitFriend(
                friendUid: doc.documentID,
                displayName: data["displayName"] as? String ?? "Friend",
                email: data["email"] as? String ?? "",
                status: status,
                photoURL: data["photoURL"] as? String
            )
        }
        guard !edges.isEmpty else { return [] }

        // The photo/name stored on a friend edge is a snapshot taken when the
        // friendship (or request) was created. Security rules forbid the other
        // party from rewriting your edge, so a friend who later changes their
        // picture can't push it onto your copy. Instead we re-read each friend's
        // live profile here (reads are always allowed) and refresh the
        // denormalized name/photo, so an updated avatar shows up to everyone on
        // their next load — friends list and friend-request rows alike.
        let liveProfiles = (try? await userSnapshots(uids: edges.map(\.friendUid))) ?? [:]
        for index in edges.indices {
            guard let live = liveProfiles[edges[index].friendUid] else { continue }
            if let livePhoto = live.photoURL, !livePhoto.isEmpty {
                edges[index].photoURL = livePhoto
            }
            if !live.displayName.isEmpty {
                edges[index].displayName = live.displayName
            }
        }
        return edges
    }

    func sendFriendRequest(userId: String, email: String) async throws -> SplitFriend {
        // Resolve the email to a SpendWise account.
        let matches = try await db.collection("users")
            .whereField("email", isEqualTo: email)
            .limit(to: 1)
            .getDocuments()
        guard let friendDoc = matches.documents.first else {
            throw NSError(domain: "FirebaseSplitService", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "No SpendWise account uses that email yet. Ask your friend to sign up first."
            ])
        }
        guard friendDoc.documentID != userId else {
            throw NSError(domain: "FirebaseSplitService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "That's your own email."
            ])
        }
        return try await sendFriendRequest(userId: userId, friendUid: friendDoc.documentID)
    }

    func sendFriendRequest(userId: String, friendUid: String) async throws -> SplitFriend {
        guard friendUid != userId else {
            throw NSError(domain: "FirebaseSplitService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "That's you."
            ])
        }
        let friendDoc = try await db.collection("users").document(friendUid).getDocument()
        guard let friendData = friendDoc.data() else {
            throw NSError(domain: "FirebaseSplitService", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "That account no longer exists."
            ])
        }
        let friendName = friendData["displayName"] as? String ?? "Friend"
        let friendEmail = friendData["email"] as? String ?? ""

        // If they already requested YOU, don't create a counter-request —
        // surface it so the UI can tell the user to accept instead.
        let existing = try await db.collection("users").document(userId)
            .collection("friends").document(friendUid).getDocument()
        if let existingData = existing.data() {
            let status = FriendStatus(rawValue: existingData["status"] as? String ?? "") ?? .accepted
            switch status {
            case .accepted:
                throw NSError(domain: "FirebaseSplitService", code: 409, userInfo: [
                    NSLocalizedDescriptionKey: "You're already friends with \(friendName)."
                ])
            case .incoming:
                throw NSError(domain: "FirebaseSplitService", code: 409, userInfo: [
                    NSLocalizedDescriptionKey: "\(friendName) already sent you a request — accept it from the Split tab."
                ])
            case .outgoing:
                throw NSError(domain: "FirebaseSplitService", code: 409, userInfo: [
                    NSLocalizedDescriptionKey: "Request already sent. Waiting on \(friendName)."
                ])
            }
        }

        let meDoc = try await db.collection("users").document(userId).getDocument()
        let meData = meDoc.data() ?? [:]

        // Both edges in one batch: outgoing on the sender, incoming on the
        // receiver. Nobody is "friends" until the receiver accepts.
        // Profile photos are denormalized onto the edges so friend lists
        // render faces without extra reads.
        let friendPhoto = friendData["photoURL"] as? String
        let batch = db.batch()
        var myEdge: [String: Any] = [
            "displayName": friendName,
            "email": friendEmail,
            "status": "outgoing",
            "addedAt": FieldValue.serverTimestamp(),
        ]
        if let friendPhoto { myEdge["photoURL"] = friendPhoto }
        batch.setData(myEdge, forDocument: db.collection("users").document(userId)
            .collection("friends").document(friendUid))

        var theirEdge: [String: Any] = [
            "displayName": meData["displayName"] as? String ?? "Friend",
            "email": meData["email"] as? String ?? "",
            "status": "incoming",
            "addedAt": FieldValue.serverTimestamp(),
        ]
        if let myPhoto = meData["photoURL"] as? String { theirEdge["photoURL"] = myPhoto }
        batch.setData(theirEdge, forDocument: db.collection("users").document(friendUid)
            .collection("friends").document(userId))
        try await batch.commit()

        return SplitFriend(friendUid: friendUid, displayName: friendName, email: friendEmail, status: .outgoing, photoURL: friendPhoto)
    }

    func respondToFriendRequest(userId: String, friendUid: String, accept: Bool) async throws {
        let myEdge = db.collection("users").document(userId)
            .collection("friends").document(friendUid)
        let theirEdge = db.collection("users").document(friendUid)
            .collection("friends").document(userId)

        let batch = db.batch()
        if accept {
            batch.updateData(["status": "accepted"], forDocument: myEdge)
            batch.updateData(["status": "accepted"], forDocument: theirEdge)
        } else {
            // Decline (or cancel a sent request): the edge vanishes from both sides.
            batch.deleteDocument(myEdge)
            batch.deleteDocument(theirEdge)
        }
        try await batch.commit()
    }

    func removeFriend(userId: String, friendUid: String) async throws {
        try await db.collection("users").document(userId)
            .collection("friends").document(friendUid).delete()
        try await db.collection("users").document(friendUid)
            .collection("friends").document(userId).delete()
    }

    func searchUsers(matching query: String, excluding userId: String) async throws -> [SplitFriend] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }

        // Firestore has no contains-search; prefix ranges over a few field
        // variants cover the practical cases. (Proper fix later: a lowercased
        // `searchName` field backfilled on profile writes.)
        let lower = trimmed.lowercased()
        let capitalized = lower.prefix(1).uppercased() + lower.dropFirst()
        let prefixes: [(field: String, value: String)] = [
            ("email", lower),
            ("displayName", trimmed),
            ("displayName", capitalized),
            ("displayName", lower),
        ]

        var seen = Set<String>()
        var results: [SplitFriend] = []
        for (field, value) in prefixes {
            let snapshot = try await db.collection("users")
                .whereField(field, isGreaterThanOrEqualTo: value)
                .whereField(field, isLessThan: value + "\u{f8ff}")
                .limit(to: 8)
                .getDocuments()
            for doc in snapshot.documents {
                guard doc.documentID != userId, !seen.contains(doc.documentID) else { continue }
                seen.insert(doc.documentID)
                let data = doc.data()
                results.append(SplitFriend(
                    friendUid: doc.documentID,
                    displayName: data["displayName"] as? String ?? "User",
                    email: data["email"] as? String ?? "",
                    photoURL: data["photoURL"] as? String
                ))
            }
        }
        return Array(results.prefix(10))
    }

    // MARK: Shared expenses

    func splitExpenses(userId: String) async throws -> [SplitExpense] {
        // array-contains alone needs no composite index; combining it with a
        // server-side order(by:) does — and a missing index makes the query
        // throw on EVERY load (even an empty collection). Sort in memory.
        let snapshot = try await db.collection("splitExpenses")
            .whereField("participants", arrayContains: userId)
            .getDocuments()

        let expenses: [SplitExpense] = snapshot.documents.compactMap {
            Self.mapSplitExpense(id: $0.documentID, data: $0.data())
        }
        return expenses.sorted { $0.createdAt > $1.createdAt }
    }

    private static func mapSplitExpense(id: String, data: [String: Any]) -> SplitExpense? {
        guard let amount = FirestoreHelpers.toDecimal(data["amount"]) else { return nil }
        let rawSplits = data["splitAmounts"] as? [String: Any] ?? [:]
        var splits: [String: Decimal] = [:]
        for (uid, value) in rawSplits {
            splits[uid] = FirestoreHelpers.toDecimal(value) ?? 0
        }
        return SplitExpense(
            id: id,
            description: data["description"] as? String ?? "",
            amount: amount,
            currency: data["currency"] as? String ?? "USD",
            paidBy: data["paidBy"] as? String ?? "",
            participants: data["participants"] as? [String] ?? [],
            splitAmounts: splits,
            groupId: data["groupId"] as? String,
            createdBy: data["createdBy"] as? String ?? "",
            createdAt: FirestoreHelpers.toDate(data["createdAt"]) ?? Date(),
            settlementCurrency: data["settlementCurrency"] as? String,
            fxRateToSettlement: FirestoreHelpers.toDecimal(data["fxRateToSettlement"])
        )
    }

    func addSplitExpense(_ expense: SplitExpense) async throws {
        var splits: [String: Double] = [:]
        for (uid, value) in expense.splitAmounts {
            splits[uid] = FirestoreHelpers.toFirestoreNumber(value)
        }
        var payload: [String: Any] = [
            "description": expense.description,
            "amount": FirestoreHelpers.toFirestoreNumber(expense.amount),
            "currency": expense.currency,
            "paidBy": expense.paidBy,
            "participants": expense.participants,
            "splitAmounts": splits,
            "createdBy": expense.createdBy,
            "createdAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp(),
            // Frozen FX snapshot — always persist a concrete settlement
            // currency + rate so balances are identical on every member's
            // device and can't drift when live rates move.
            "settlementCurrency": expense.resolvedSettlementCurrency,
            "fxRateToSettlement": FirestoreHelpers.toFirestoreNumber(expense.resolvedRate),
        ]
        if let groupId = expense.groupId {
            payload["groupId"] = groupId
        }
        try await db.collection("splitExpenses").document(expense.id).setData(payload)
    }

    /// Overwrites an existing split expense's fields. Unlike `addSplitExpense`,
    /// `createdAt` is preserved as-is (a `Timestamp`, not `serverTimestamp()`)
    /// so an edit doesn't bump the expense to the top of everyone's activity
    /// feed as if it were brand new — only `updatedAt` moves.
    func updateSplitExpense(_ expense: SplitExpense) async throws {
        var splits: [String: Double] = [:]
        for (uid, value) in expense.splitAmounts {
            splits[uid] = FirestoreHelpers.toFirestoreNumber(value)
        }
        var payload: [String: Any] = [
            "description": expense.description,
            "amount": FirestoreHelpers.toFirestoreNumber(expense.amount),
            "currency": expense.currency,
            "paidBy": expense.paidBy,
            "participants": expense.participants,
            "splitAmounts": splits,
            "createdBy": expense.createdBy,
            "createdAt": Timestamp(date: expense.createdAt),
            "updatedAt": FieldValue.serverTimestamp(),
            "settlementCurrency": expense.resolvedSettlementCurrency,
            "fxRateToSettlement": FirestoreHelpers.toFirestoreNumber(expense.resolvedRate),
        ]
        if let groupId = expense.groupId {
            payload["groupId"] = groupId
        } else {
            payload["groupId"] = FieldValue.delete()
        }
        try await db.collection("splitExpenses").document(expense.id).setData(payload)
    }

    func deleteSplitExpense(id: String) async throws {
        try await db.collection("splitExpenses").document(id).delete()
    }

    // MARK: Change receipts

    func changeEvents(userId: String) async throws -> [SplitChangeEvent] {
        let snapshot = try await db.collection("splitEvents")
            .whereField("participants", arrayContains: userId)
            .order(by: "createdAt", descending: true)
            .limit(to: 200)
            .getDocuments()

        return snapshot.documents.compactMap { doc -> SplitChangeEvent? in
            let data = doc.data()
            guard let kindRaw = data["type"] as? String,
                  let kind = SplitChangeEvent.Kind(rawValue: kindRaw),
                  let actorUid = data["actorUid"] as? String,
                  let currency = data["currency"] as? String,
                  let createdAt = FirestoreHelpers.toDate(data["createdAt"]) else {
                return nil
            }

            var deltas: [String: Decimal] = [:]
            if let raw = data["shareDeltas"] as? [String: Any] {
                for (uid, value) in raw {
                    if let decimal = FirestoreHelpers.toDecimal(value) {
                        deltas[uid] = decimal
                    }
                }
            }

            return SplitChangeEvent(
                id: doc.documentID,
                kind: kind,
                groupId: data["groupId"] as? String,
                expenseId: data["expenseId"] as? String,
                actorUid: actorUid,
                title: data["title"] as? String ?? "",
                previousTitle: data["previousTitle"] as? String,
                beforeAmount: FirestoreHelpers.toDecimal(data["beforeAmount"]),
                afterAmount: FirestoreHelpers.toDecimal(data["afterAmount"]),
                currency: currency,
                shareDeltas: deltas,
                participants: data["participants"] as? [String] ?? [],
                createdAt: createdAt
            )
        }
    }

    // MARK: Settlements

    func settlements(userId: String) async throws -> [SplitSettlement] {
        // Firestore can't OR across fields — two queries, merged (same as web).
        async let fromSnapshot = db.collection("settlements")
            .whereField("fromUid", isEqualTo: userId).getDocuments()
        async let toSnapshot = db.collection("settlements")
            .whereField("toUid", isEqualTo: userId).getDocuments()

        var seen = Set<String>()
        var results: [SplitSettlement] = []
        for snapshot in [try await fromSnapshot, try await toSnapshot] {
            for doc in snapshot.documents {
                guard !seen.contains(doc.documentID) else { continue }
                seen.insert(doc.documentID)
                guard let settlement = Self.mapSettlement(id: doc.documentID, data: doc.data()) else { continue }
                results.append(settlement)
            }
        }
        return results.sorted { $0.createdAt > $1.createdAt }
    }

    func memberProfiles(uids: [String]) async throws -> [SplitMemberProfile] {
        guard !uids.isEmpty else { return [] }
        // Firestore `in` queries cap at 10 ids — chunk and merge.
        var profiles: [SplitMemberProfile] = []
        let snapshots = try await userSnapshots(uids: uids)
        for snapshot in snapshots.values {
            profiles.append(SplitMemberProfile(
                uid: snapshot.uid,
                displayName: snapshot.displayName,
                photoURL: snapshot.photoURL
            ))
        }
        return profiles
    }

    func groupSettlements(groupId: String) async throws -> [SplitSettlement] {
        // Single-field equality — no composite index needed. Readable by all
        // group members per the rules' membership check.
        let snapshot = try await db.collection("settlements")
            .whereField("groupId", isEqualTo: groupId)
            .getDocuments()
        return snapshot.documents
            .compactMap { Self.mapSettlement(id: $0.documentID, data: $0.data()) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private static func mapSettlement(id: String, data: [String: Any]) -> SplitSettlement? {
        guard let amount = FirestoreHelpers.toDecimal(data["amount"]) else { return nil }
        return SplitSettlement(
            id: id,
            fromUid: data["fromUid"] as? String ?? "",
            toUid: data["toUid"] as? String ?? "",
            amount: amount,
            currency: data["currency"] as? String ?? "USD",
            note: data["note"] as? String,
            groupId: data["groupId"] as? String,
            createdBy: data["createdBy"] as? String ?? "",
            createdAt: FirestoreHelpers.toDate(data["createdAt"]) ?? Date(),
            settlementCurrency: data["settlementCurrency"] as? String,
            fxRateToSettlement: FirestoreHelpers.toDecimal(data["fxRateToSettlement"])
        )
    }

    func addSettlement(_ settlement: SplitSettlement) async throws {
        var payload: [String: Any] = [
            "fromUid": settlement.fromUid,
            "toUid": settlement.toUid,
            "amount": FirestoreHelpers.toFirestoreNumber(settlement.amount),
            "currency": settlement.currency,
            "createdBy": settlement.createdBy,
            "createdAt": FieldValue.serverTimestamp(),
            "settlementCurrency": settlement.resolvedSettlementCurrency,
            "fxRateToSettlement": FirestoreHelpers.toFirestoreNumber(settlement.resolvedRate),
        ]
        if let note = settlement.note {
            payload["note"] = note
        }
        if let groupId = settlement.groupId {
            payload["groupId"] = groupId
        }
        try await db.collection("settlements").document(settlement.id).setData(payload)
    }

    // MARK: Groups

    func groups(userId: String) async throws -> [SplitGroup] {
        let snapshot = try await db.collection("splitGroups")
            .whereField("memberUids", arrayContains: userId)
            .getDocuments()

        return snapshot.documents.map { Self.mapGroup(id: $0.documentID, data: $0.data()) }
        .sorted { $0.createdAt > $1.createdAt }
    }

    private static func mapGroup(id: String, data: [String: Any]) -> SplitGroup {
        SplitGroup(
            id: id,
            name: data["name"] as? String ?? "Group",
            memberUids: data["memberUids"] as? [String] ?? [],
            memberNames: data["memberNames"] as? [String: String] ?? [:],
            createdBy: data["createdBy"] as? String ?? "",
            createdAt: FirestoreHelpers.toDate(data["createdAt"]) ?? Date(),
            currency: data["currency"] as? String,
            coverEmoji: data["coverEmoji"] as? String,
            coverPhotoURL: data["coverPhotoURL"] as? String,
            budget: FirestoreHelpers.toDecimal(data["budget"]),
            kindRawValue: data["kind"] as? String,
            statusRawValue: data["status"] as? String,
            closedAt: FirestoreHelpers.toDate(data["closedAt"]),
            closedBy: data["closedBy"] as? String
        )
    }

    func setGroupStatus(id: String, closed: Bool, actorUid: String) async throws {
        var payload: [String: Any] = [
            "status": closed ? "closed" : "active"
        ]
        if closed {
            payload["closedAt"] = FieldValue.serverTimestamp()
            payload["closedBy"] = actorUid
        } else {
            payload["closedAt"] = FieldValue.delete()
            payload["closedBy"] = FieldValue.delete()
        }
        try await db.collection("splitGroups").document(id).updateData(payload)
    }

    func createGroup(_ group: SplitGroup) async throws {
        let profilesByUid = try await userSnapshots(uids: group.memberUids)
        var memberNames = group.memberNames
        for uid in group.memberUids {
            if let profile = profilesByUid[uid] {
                memberNames[uid] = profile.displayName
            } else if memberNames[uid]?.caseInsensitiveCompare("you") == .orderedSame {
                memberNames[uid] = "Friend"
            }
        }

        var payload: [String: Any] = [
            "name": group.name,
            "memberUids": group.memberUids,
            "memberNames": memberNames,
            "createdBy": group.createdBy,
            "createdAt": FieldValue.serverTimestamp(),
        ]
        if let currency = group.currency {
            payload["currency"] = currency
        }
        if let coverEmoji = group.coverEmoji {
            payload["coverEmoji"] = coverEmoji
        }
        if let coverPhotoURL = group.coverPhotoURL {
            payload["coverPhotoURL"] = coverPhotoURL
        }
        if let budget = group.budget {
            payload["budget"] = FirestoreHelpers.toFirestoreNumber(budget)
        }
        if let kind = group.kindRawValue {
            payload["kind"] = kind
        }
        try await db.collection("splitGroups").document(group.id).setData(payload)

        // Group membership should also unlock direct Split relationships:
        // if A creates a group with B and C, B and C should see each other
        // as accepted friends instead of being stuck as anonymous co-members.
        do {
            try await ensureAcceptedFriendEdges(for: group, profilesByUid: profilesByUid)
        } catch {
            // Do not roll back the group if the relationship side-effect is
            // blocked by older deployed rules. New rules allow this write.
            print("SpendWise Split: group created but friend edge sync failed: \(error.localizedDescription)")
        }
    }

    func updateGroup(_ group: SplitGroup) async throws {
        // Resolve fresh display names for the (possibly changed) roster, same
        // as createGroup, so member names never go stale.
        let profilesByUid = try await userSnapshots(uids: group.memberUids)
        var memberNames = group.memberNames
        for uid in group.memberUids {
            if let profile = profilesByUid[uid] {
                memberNames[uid] = profile.displayName
            }
        }

        var payload: [String: Any] = [
            "name": group.name,
            "memberUids": group.memberUids,
            "memberNames": memberNames,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
        // Use FieldValue.delete() so clearing a field (e.g. removing a budget)
        // actually removes it rather than leaving a stale value.
        payload["currency"] = group.currency ?? FieldValue.delete()
        payload["coverEmoji"] = group.coverEmoji ?? FieldValue.delete()
        payload["coverPhotoURL"] = group.coverPhotoURL ?? FieldValue.delete()
        payload["budget"] = group.budget.map { FirestoreHelpers.toFirestoreNumber($0) } ?? FieldValue.delete()
        payload["kind"] = group.kindRawValue ?? FieldValue.delete()

        try await db.collection("splitGroups").document(group.id).setData(payload, merge: true)

        // Newly added members become mutual friends, same as at creation.
        do {
            try await ensureAcceptedFriendEdges(for: group, profilesByUid: profilesByUid)
        } catch {
            print("SpendWise Split: group updated but friend edge sync failed: \(error.localizedDescription)")
        }
    }

    func deleteGroup(id: String) async throws {
        try await db.collection("splitGroups").document(id).delete()
    }

    private func userSnapshots(uids: [String]) async throws -> [String: SplitUserSnapshot] {
        let uniqueUids = Array(Set(uids.filter { !$0.isEmpty }))
        guard !uniqueUids.isEmpty else { return [:] }

        var snapshots: [String: SplitUserSnapshot] = [:]
        for chunk in stride(from: 0, to: uniqueUids.count, by: 10).map({ Array(uniqueUids[$0..<min($0 + 10, uniqueUids.count)]) }) {
            let snapshot = try await db.collection("users")
                .whereField(FieldPath.documentID(), in: chunk)
                .getDocuments()
            for doc in snapshot.documents {
                let data = doc.data()
                snapshots[doc.documentID] = SplitUserSnapshot(
                    uid: doc.documentID,
                    displayName: data["displayName"] as? String ?? "Friend",
                    email: data["email"] as? String ?? "",
                    photoURL: data["photoURL"] as? String
                )
            }
        }
        return snapshots
    }

    private func ensureAcceptedFriendEdges(
        for group: SplitGroup,
        profilesByUid: [String: SplitUserSnapshot]
    ) async throws {
        let memberUids = group.memberUids.filter { !$0.isEmpty }
        guard memberUids.count >= 2 else { return }

        let batch = db.batch()
        for leftIndex in memberUids.indices {
            for rightIndex in memberUids.indices where rightIndex > leftIndex {
                let leftUid = memberUids[leftIndex]
                let rightUid = memberUids[rightIndex]
                guard leftUid != rightUid else { continue }

                let leftProfile = profilesByUid[leftUid]
                let rightProfile = profilesByUid[rightUid]
                batch.setData(
                    friendEdgePayload(for: rightProfile, fallbackUid: rightUid, groupId: group.id),
                    forDocument: db.collection("users").document(leftUid).collection("friends").document(rightUid),
                    merge: true
                )
                batch.setData(
                    friendEdgePayload(for: leftProfile, fallbackUid: leftUid, groupId: group.id),
                    forDocument: db.collection("users").document(rightUid).collection("friends").document(leftUid),
                    merge: true
                )
            }
        }
        try await batch.commit()
    }

    private func friendEdgePayload(
        for profile: SplitUserSnapshot?,
        fallbackUid: String,
        groupId: String
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "displayName": profile?.displayName ?? "Friend",
            "email": profile?.email ?? "",
            "status": "accepted",
            "addedAt": FieldValue.serverTimestamp(),
            "source": "group",
            "sourceGroupId": groupId,
            "friendUid": profile?.uid ?? fallbackUid,
        ]
        if let photoURL = profile?.photoURL {
            payload["photoURL"] = photoURL
        }
        return payload
    }
}
