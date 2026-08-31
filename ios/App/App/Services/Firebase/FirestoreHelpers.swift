import Foundation
import FirebaseAuth
import FirebaseFirestore
import SpendWiseNativeCore
#if canImport(FirebaseAppCheck)
import FirebaseAppCheck
#endif

// MARK: - FirebaseFunctionsClient
//
// Minimal authenticated client for the SpendWise Cloud Functions API (the
// Express `api` function). Every request carries a Firebase ID token and,
// per the backend's auth middleware, a `userId` in the body that must match
// the token's uid.
//
// Today it hosts one call — resolving an email to a uid for "add friend by
// email" — kept server-side so email never has to live on the public user
// profile document.
enum FirebaseFunctionsClient {
    /// Resolve an EXACT email address to a SpendWise account uid via the
    /// backend. Returns the matched uid, or throws a user-facing error when
    /// no account uses that email (or the network/auth is unavailable).
    static func lookupUidByEmail(requesterUid: String, email: String) async throws -> String {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanEmail.contains("@"), cleanEmail.contains(".") else {
            throw apiError(400, "Enter a valid email address.")
        }

        let payload: [String: Any] = ["userId": requesterUid, "email": cleanEmail]
        let response = try await post(path: "split/lookup-email", body: payload)

        guard let uid = response["uid"] as? String, !uid.isEmpty else {
            throw apiError(404, "No SpendWise account uses that email yet. Ask your friend to sign up first.")
        }
        return uid
    }

    /// Disconnect a linked bank connection through the backend. The server
    /// revokes the item at Plaid and deletes its access token with the Admin
    /// SDK — the client can no longer delete `plaidTokens` directly, so this
    /// is the only path that also revokes the live link.
    static func disconnectPlaid(requesterUid: String, connectionId: String) async throws {
        _ = try await post(
            path: "plaid/disconnect",
            body: ["userId": requesterUid, "connectionId": connectionId]
        )
    }

    /// Revokes every Plaid item this account holds and DELETES both the
    /// access tokens and the `bankConnections` documents.
    ///
    /// Distinct from `disconnectPlaid`, which keeps the connection document
    /// and marks it `disconnected` so the user still sees the bank was once
    /// linked. Account deletion needs the records gone — and `firestore.rules`
    /// forbids the client from deleting them, so the server has to.
    static func purgePlaidArtifacts(requesterUid: String) async throws {
        _ = try await post(path: "plaid/purge", body: ["userId": requesterUid])
    }

    static func createPlaidLinkToken(requesterUid: String) async throws -> String {
        let response = try await post(
            path: "plaid/create-link-token",
            body: ["userId": requesterUid]
        )
        guard let token = response["linkToken"] as? String, !token.isEmpty else {
            throw apiError(502, "The bank connection could not be started.")
        }
        return token
    }

    static func createPlaidUpdateLinkToken(
        requesterUid: String,
        connectionId: String
    ) async throws -> String {
        let response = try await post(
            path: "plaid/create-update-link-token",
            body: ["userId": requesterUid, "connectionId": connectionId]
        )
        guard let token = response["linkToken"] as? String, !token.isEmpty else {
            throw apiError(502, "The bank connection could not be reopened.")
        }
        return token
    }

    static func exchangePlaidPublicToken(
        requesterUid: String,
        publicToken: String,
        linkSessionId: String?
    ) async throws -> [String: Any] {
        var body: [String: Any] = [
            "userId": requesterUid,
            "publicToken": publicToken,
        ]
        if let linkSessionId, !linkSessionId.isEmpty {
            body["linkSessionId"] = linkSessionId
        }
        return try await post(path: "plaid/exchange-public-token", body: body, timeout: 90)
    }

    static func syncPlaid(
        requesterUid: String,
        connectionId: String? = nil
    ) async throws -> [String: Any] {
        var body: [String: Any] = ["userId": requesterUid]
        if let connectionId, !connectionId.isEmpty {
            body["connectionId"] = connectionId
        }
        return try await post(path: "plaid/sync-transactions", body: body, timeout: 90)
    }

    /// Server-authoritative Split expense write. The backend validates the
    /// entire money vector and relationship permissions before the document
    /// can exist, so listeners and notification triggers never observe an
    /// invalid split, even briefly.
    static func writeSplitExpense(
        requesterUid: String,
        expense: SplitExpense,
        operation: String,
        expectedRevision: Int? = nil
    ) async throws -> Int {
        var splitAmounts: [String: Double] = [:]
        for (uid, amount) in expense.splitAmounts {
            splitAmounts[uid] = FirestoreHelpers.toFirestoreAmount(amount, currencyCode: expense.currency)
        }
        var expenseBody: [String: Any] = [
            "description": expense.description,
            "amount": FirestoreHelpers.toFirestoreAmount(expense.amount, currencyCode: expense.currency),
            "currency": expense.currency,
            "settlementCurrency": expense.resolvedSettlementCurrency,
            "fxRateToSettlement": FirestoreHelpers.toFirestoreRate(expense.resolvedRate),
            "paidBy": expense.paidBy,
            "participants": expense.participants,
            "splitAmounts": splitAmounts,
            "createdBy": expense.createdBy,
        ]
        if let groupId = expense.groupId { expenseBody["groupId"] = groupId }
        if operation == "create" {
            expenseBody["createdAtMillis"] = Int64(expense.createdAt.timeIntervalSince1970 * 1_000)
        }

        var body: [String: Any] = [
            "userId": requesterUid,
            "operation": operation,
            "expenseId": expense.id,
            "expense": expenseBody,
        ]
        if let expectedRevision { body["expectedRevision"] = expectedRevision }

        let response = try await post(path: "split/expenses", body: body)
        guard let revision = (response["revision"] as? NSNumber)?.intValue,
              revision >= 1 else {
            throw apiError(502, "The server saved an invalid expense revision.")
        }
        return revision
    }

    // MARK: Transport

    private static func post(
        path: String,
        body: [String: Any],
        timeout: TimeInterval = 20
    ) async throws -> [String: Any] {
        guard let base = SpendWiseBackendAPI.baseURL else {
            throw apiError(500, "The app isn't configured to reach the server.")
        }
        guard let user = Auth.auth().currentUser else {
            throw apiError(401, "Please sign in again to continue.")
        }

        let token = try await user.getIDToken()

        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        // App Check: prove this is a genuine build of the app. The backend
        // enforces this header, so attach it whenever App Check is linked.
        #if canImport(FirebaseAppCheck)
        let appCheckToken = try await AppCheck.appCheck().token(forcingRefresh: false)
        request.setValue(appCheckToken.token, forHTTPHeaderField: "X-Firebase-AppCheck")
        #endif

        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = timeout

        let (data, urlResponse) = try await URLSession.shared.data(for: request)
        guard let http = urlResponse as? HTTPURLResponse else {
            throw apiError(500, "Something went wrong. Please try again.")
        }

        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        guard (200..<300).contains(http.statusCode) else {
            // Surface the backend's own written message when present; it is
            // already user-safe (never raw provider/internal text).
            let message = (json["error"] as? String) ?? "Something went wrong. Please try again."
            throw apiError(
                http.statusCode,
                message,
                serverCode: json["code"] as? String,
                currentRevision: (json["currentRevision"] as? NSNumber)?.intValue
            )
        }
        return json
    }

    private static func apiError(
        _ code: Int,
        _ message: String,
        serverCode: String? = nil,
        currentRevision: Int? = nil
    ) -> NSError {
        var userInfo: [String: Any] = [NSLocalizedDescriptionKey: message]
        if let serverCode { userInfo["serverCode"] = serverCode }
        if let currentRevision { userInfo["currentRevision"] = currentRevision }
        return NSError(domain: "FirebaseFunctionsClient", code: code, userInfo: userInfo)
    }
}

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
    /// Parses a Firestore number without imposing a currency's precision.
    ///
    /// Rounded to `rateScale` places only, which strips the artefacts of the
    /// JSON double round-trip (0.1 + 0.2 noise) while preserving values that
    /// are legitimately finer than cents. This used to round to 2 places for
    /// EVERYTHING it parsed, including `fxRateToSettlement` — so a THB→USD
    /// rate of 0.028 came back as 0.03, a 7% error applied to every
    /// cross-currency balance in the ledger.
    ///
    /// For an amount, prefer `toAmount(_:currencyCode:)`, which rounds to the
    /// currency's smallest payable unit.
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
        return round(value, places: rateScale)
    }

    /// Parses a monetary amount and rounds it to the currency's smallest
    /// payable unit — 2 places for dollars, 0 for yen, 3 for dinar.
    static func toAmount(_ value: Any?, currencyCode: String) -> Decimal? {
        guard let parsed = toDecimal(value) else { return nil }
        return SupportedCurrencies.round(parsed, currencyCode: currencyCode)
    }

    /// Serialises a monetary amount at the currency's precision.
    ///
    /// The old `toFirestoreNumber` rounded every amount to 2 places on the way
    /// out, which for KWD, BHD and OMR — three decimal places — silently
    /// discarded the third digit. That is not a display quirk: it is the
    /// stored value, so the money was gone from the ledger permanently.
    static func toFirestoreAmount(_ decimal: Decimal, currencyCode: String) -> Double {
        NSDecimalNumber(
            decimal: SupportedCurrencies.round(decimal, currencyCode: currencyCode)
        ).doubleValue
    }

    /// Serialises an exchange rate. Rates are not money and must not be
    /// rounded to a currency's minor unit.
    static func toFirestoreRate(_ decimal: Decimal) -> Double {
        NSDecimalNumber(decimal: round(decimal, places: rateScale)).doubleValue
    }

    /// Serialises a value whose currency is genuinely not knowable at this
    /// layer, at two decimal places.
    ///
    /// Used for `amountHome` (the home currency lives on the profile, not on
    /// the expense) and for the mixed-currency monthly aggregates, which the
    /// summary writer already documents as approximate — it persists a
    /// per-currency breakdown alongside the headline for exactly that reason.
    ///
    /// This is the one place the old blanket two-decimal assumption survives,
    /// and it is a KNOWN gap: for a user whose home currency is yen or dinar,
    /// `amountHome` is still rounded to cents. Closing it means carrying the
    /// home currency into this layer.
    static func toFirestoreNumber(_ decimal: Decimal) -> Double {
        NSDecimalNumber(decimal: round(decimal, places: 2)).doubleValue
    }

    /// Decimal places kept for exchange rates. Eight is well beyond any
    /// published rate's precision and far inside Double's exact range.
    private static let rateScale = 8

    private static func round(_ value: Decimal, places: Int) -> Decimal {
        var result = Decimal()
        var mutable = value
        NSDecimalRound(&result, &mutable, places, .plain)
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

/// Merges the two settlement listeners (fromUid / toUid) into one complete
/// answer. Holds each side's latest delivery and only emits once BOTH have
/// arrived — a half-merged first paint would look like payments vanished.
private final class FirebaseUserSettlementsMerger: @unchecked Sendable {
    private let lock = NSLock()
    private var fromDocs: [SplitSettlement]?
    private var toDocs: [SplitSettlement]?
    private let onUpdate: ([SplitSettlement]) -> Void

    init(onUpdate: @escaping ([SplitSettlement]) -> Void) {
        self.onUpdate = onUpdate
    }

    func updateFrom(_ docs: [SplitSettlement]) {
        lock.lock()
        fromDocs = docs
        let merged = mergedLocked()
        lock.unlock()
        if let merged { onUpdate(merged) }
    }

    func updateTo(_ docs: [SplitSettlement]) {
        lock.lock()
        toDocs = docs
        let merged = mergedLocked()
        lock.unlock()
        if let merged { onUpdate(merged) }
    }

    private func mergedLocked() -> [SplitSettlement]? {
        guard let fromDocs, let toDocs else { return nil }
        var seen = Set<String>()
        var merged: [SplitSettlement] = []
        for doc in fromDocs + toDocs where seen.insert(doc.id).inserted {
            merged.append(doc)
        }
        return merged.sorted { $0.createdAt > $1.createdAt }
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

        // The WHOLE room's bills, live — rules grant group members read on
        // group expenses, so the feed carries the same complete ledger the
        // balances compute from. (Requires the rules deploy.)
        let expensesListener = db.collection("splitExpenses")
            .whereField("groupId", isEqualTo: groupId)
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

    /// EVERYTHING the user is on, live: five snapshot listeners covering
    /// their expenses, both directions of their settlements, their groups,
    /// their friend edges, and their amendment history. This is what makes
    /// the Split tab update instantly — including writes by other members
    /// and by the same account on another device — instead of waiting for
    /// a pull-to-refresh.
    func observeUserSplitData(
        userId: String,
        onUpdate: @escaping (SplitUserRealtimeUpdate) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription? {
        guard !userId.isEmpty else { return nil }

        let expensesListener = db.collection("splitExpenses")
            .whereField("participants", arrayContains: userId)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onError("Couldn't keep split expenses live: \(error.localizedDescription)")
                    return
                }
                guard let snapshot else { return }
                let expenses = snapshot.documents
                    .compactMap { Self.mapSplitExpense(id: $0.documentID, data: $0.data()) }
                    .sorted { $0.createdAt > $1.createdAt }
                onUpdate(.expenses(expenses))
            }

        // Firestore can't OR across fields — two settlement listeners
        // (paid / received), merged before delivery so the consumer always
        // sees ONE complete answer for "my settlements".
        let settlementsMerger = FirebaseUserSettlementsMerger { onUpdate(.settlements($0)) }
        let settlementsFromListener = db.collection("settlements")
            .whereField("fromUid", isEqualTo: userId)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onError("Couldn't keep settlements live: \(error.localizedDescription)")
                    return
                }
                guard let snapshot else { return }
                settlementsMerger.updateFrom(snapshot.documents.compactMap {
                    Self.mapSettlement(id: $0.documentID, data: $0.data())
                })
            }
        let settlementsToListener = db.collection("settlements")
            .whereField("toUid", isEqualTo: userId)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onError("Couldn't keep settlements live: \(error.localizedDescription)")
                    return
                }
                guard let snapshot else { return }
                settlementsMerger.updateTo(snapshot.documents.compactMap {
                    Self.mapSettlement(id: $0.documentID, data: $0.data())
                })
            }

        let groupsListener = db.collection("splitGroups")
            .whereField("memberUids", arrayContains: userId)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onError("Couldn't keep groups live: \(error.localizedDescription)")
                    return
                }
                guard let snapshot else { return }
                let groups = snapshot.documents
                    .map { Self.mapGroup(id: $0.documentID, data: $0.data()) }
                    .sorted { $0.createdAt > $1.createdAt }
                onUpdate(.groups(groups))
            }

        let friendsListener = db.collection("users").document(userId)
            .collection("friends")
            .addSnapshotListener { snapshot, error in
                if let error {
                    onError("Couldn't keep friends live: \(error.localizedDescription)")
                    return
                }
                guard let snapshot else { return }
                onUpdate(.friends(snapshot.documents.map {
                    Self.mapFriendEdge(id: $0.documentID, data: $0.data())
                }))
            }

        // Same query (and index) the one-shot changeEvents() uses.
        let eventsListener = db.collection("splitEvents")
            .whereField("participants", arrayContains: userId)
            .order(by: "createdAt", descending: true)
            .limit(to: 200)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onError("Couldn't keep change history live: \(error.localizedDescription)")
                    return
                }
                guard let snapshot else { return }
                onUpdate(.changeEvents(snapshot.documents.compactMap {
                    Self.mapChangeEvent(id: $0.documentID, data: $0.data())
                }))
            }

        return FirebaseSplitRealtimeSubscription([
            expensesListener,
            settlementsFromListener,
            settlementsToListener,
            groupsListener,
            friendsListener,
            eventsListener,
        ])
    }

    // MARK: Friends

    private static func mapFriendEdge(id: String, data: [String: Any]) -> SplitFriend {
        // Edges written before requests existed have no status → they
        // were instant adds, treat as accepted.
        let status = FriendStatus(rawValue: data["status"] as? String ?? "") ?? .accepted
        return SplitFriend(
            friendUid: id,
            displayName: data["displayName"] as? String ?? "Friend",
            email: data["email"] as? String ?? "",
            status: status,
            photoURL: data["photoURL"] as? String
        )
    }

    func friends(userId: String) async throws -> [SplitFriend] {
        let snapshot = try await db.collection("users").document(userId)
            .collection("friends").getDocuments()
        var edges = snapshot.documents.map { Self.mapFriendEdge(id: $0.documentID, data: $0.data()) }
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
        // Resolve the email to a SpendWise account via the backend. Email is
        // NOT stored on the public user profile (a readable email field can be
        // range-queried to harvest every user's address), so we can't query
        // Firestore for it. The Admin SDK looks it up server-side and returns
        // at most one match — exact email only, no enumeration.
        let friendUid = try await FirebaseFunctionsClient.lookupUidByEmail(
            requesterUid: userId,
            email: email
        )
        guard friendUid != userId else {
            throw NSError(domain: "FirebaseSplitService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "That's your own email."
            ])
        }
        return try await sendFriendRequest(userId: userId, friendUid: friendUid)
    }

    func sendFriendRequest(userId: String, friendUid: String) async throws -> SplitFriend {
        guard friendUid != userId else {
            throw NSError(domain: "FirebaseSplitService", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "That's you."
            ])
        }
        // Read the target's name/photo from publicProfiles (the users doc is
        // owner-only). This is another user, so users/{friendUid} would 403.
        let friendDoc = try await db.collection("publicProfiles").document(friendUid).getDocument()
        guard let friendData = friendDoc.data() else {
            throw NSError(domain: "FirebaseSplitService", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "That account no longer exists."
            ])
        }
        let friendName = friendData["displayName"] as? String ?? "Friend"
        let friendEmail = ""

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
        //
        // Name-only: email is intentionally NOT searchable here. It no longer
        // lives on the public profile doc, and searching by email would be an
        // enumeration vector. To add someone by email, use add-by-email, which
        // resolves an EXACT address through the backend.
        let lower = trimmed.lowercased()
        let capitalized = lower.prefix(1).uppercased() + lower.dropFirst()
        let prefixes: [(field: String, value: String)] = [
            ("displayName", trimmed),
            ("displayName", capitalized),
            ("displayName", lower),
        ]

        // Search publicProfiles (name + photo only) — the one user collection
        // any signed-in person may read/query. The private users doc is
        // owner-only and isn't queryable across accounts.
        var seen = Set<String>()
        var results: [SplitFriend] = []
        for (field, value) in prefixes {
            let snapshot = try await db.collection("publicProfiles")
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
                    email: "",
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
        // The server integrity trigger flags bills whose shares don't
        // reconcile with the amount. Drop them here so a forged/broken doc
        // can never enter balance math — it simply doesn't exist to the app.
        if data["integrityFlagged"] as? Bool == true { return nil }
        guard let amount = FirestoreHelpers.toDecimal(data["amount"]) else { return nil }
        let rawSplits = data["splitAmounts"] as? [String: Any] ?? [:]
        var splits: [String: Decimal] = [:]
        for (uid, value) in rawSplits {
            splits[uid] = FirestoreHelpers.toDecimal(value) ?? 0
        }
        // ONE SEAT PER PERSON, ENFORCED AT THE BOUNDARY.
        //
        // `participants` is an array; `splitAmounts` is a map. A duplicated uid
        // ([A, victim, victim]) therefore collapses in the map but survives in
        // the array — and `balancesByCurrency` charges the payer's side once
        // PER ARRAY ELEMENT while the victim's side reads their share once.
        // The two devices then disagree: A's screen says the victim owes 100,
        // the victim's screen says 50. Double-entry stops holding.
        //
        // Nothing upstream rejects such a document: Firestore rules cannot
        // express set-cardinality (`size()` counts duplicates, `hasAll` is a
        // subset test) and the integrity trigger only walks map→array, so it
        // never sees the repeat. `addExpense` dedupes on the way out, which is
        // why the app can't create one — but decode is where documents from
        // ANY source arrive, including a tampered client or a direct API
        // write. Normalising here fixes every downstream reader at once
        // instead of asking each one to remember.
        var seenParticipants = Set<String>()
        let participants = (data["participants"] as? [String] ?? [])
            .filter { seenParticipants.insert($0).inserted }
        return SplitExpense(
            id: id,
            description: data["description"] as? String ?? "",
            amount: amount,
            currency: data["currency"] as? String ?? "USD",
            paidBy: data["paidBy"] as? String ?? "",
            participants: participants,
            splitAmounts: splits,
            groupId: data["groupId"] as? String,
            createdBy: data["createdBy"] as? String ?? "",
            createdAt: FirestoreHelpers.toDate(data["createdAt"]) ?? Date(),
            settlementCurrency: data["settlementCurrency"] as? String,
            fxRateToSettlement: FirestoreHelpers.toDecimal(data["fxRateToSettlement"]),
            revision: (data["revision"] as? NSNumber)?.intValue
                ?? data["revision"] as? Int
        )
    }

    func addSplitExpense(_ expense: SplitExpense) async throws {
        _ = try await FirebaseFunctionsClient.writeSplitExpense(
            requesterUid: expense.createdBy,
            expense: expense,
            operation: "create"
        )
    }

    /// Overwrites an existing split expense's fields. Unlike `addSplitExpense`,
    /// `createdAt` is preserved as-is (a `Timestamp`, not `serverTimestamp()`)
    /// so an edit doesn't bump the expense to the top of everyone's activity
    /// feed as if it were brand new — only `updatedAt` moves.
    func updateSplitExpense(_ expense: SplitExpense) async throws {
        _ = try await FirebaseFunctionsClient.writeSplitExpense(
            requesterUid: expense.createdBy,
            expense: expense,
            operation: "update",
            expectedRevision: max(0, expense.resolvedRevision - 1)
        )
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

        return snapshot.documents.compactMap {
            Self.mapChangeEvent(id: $0.documentID, data: $0.data())
        }
    }

    private static func mapChangeEvent(id: String, data: [String: Any]) -> SplitChangeEvent? {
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
            id: id,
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

    func groupExpenses(groupId: String) async throws -> [SplitExpense] {
        // Single-field equality — no composite index. Readable by all group
        // members per the rules' membership amendment.
        let snapshot = try await db.collection("splitExpenses")
            .whereField("groupId", isEqualTo: groupId)
            .getDocuments()
        return snapshot.documents
            .compactMap { Self.mapSplitExpense(id: $0.documentID, data: $0.data()) }
            .sorted { $0.createdAt > $1.createdAt }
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
        // The server ledger guard flags settlements it judges duplicates
        // (the same handover recorded twice). Drop them here so a flagged
        // doc can never enter balance math — it doesn't exist to the app,
        // exactly as flagged expenses don't. Deleting stays the user's call;
        // flagging just stops a duplicate from corrupting balances meanwhile.
        if data["integrityFlagged"] as? Bool == true { return nil }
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

    private static func settlementPayload(_ settlement: SplitSettlement) -> [String: Any] {
        var payload: [String: Any] = [
            "fromUid": settlement.fromUid,
            "toUid": settlement.toUid,
            "amount": FirestoreHelpers.toFirestoreAmount(settlement.amount, currencyCode: settlement.currency),
            "currency": settlement.currency,
            "createdBy": settlement.createdBy,
            "createdAt": FieldValue.serverTimestamp(),
            "settlementCurrency": settlement.resolvedSettlementCurrency,
            "fxRateToSettlement": FirestoreHelpers.toFirestoreRate(settlement.resolvedRate),
        ]
        if let note = settlement.note {
            payload["note"] = note
        }
        if let groupId = settlement.groupId {
            payload["groupId"] = groupId
        }
        return payload
    }

    func addSettlement(_ settlement: SplitSettlement) async throws {
        try await db.collection("settlements").document(settlement.id)
            .setData(Self.settlementPayload(settlement))
    }

    /// ALL-OR-NOTHING: a friend-level settle spans several ledgers; these
    /// docs land in one batched commit so a mid-flight failure can never
    /// leave half the payment recorded.
    func addSettlements(_ settlements: [SplitSettlement]) async throws {
        guard !settlements.isEmpty else { return }
        let batch = db.batch()
        for settlement in settlements {
            batch.setData(
                Self.settlementPayload(settlement),
                forDocument: db.collection("settlements").document(settlement.id)
            )
        }
        try await batch.commit()
    }

    func deleteSettlement(id: String) async throws {
        try await db.collection("settlements").document(id).delete()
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
            closedBy: data["closedBy"] as? String,
            startDate: FirestoreHelpers.toDate(data["startDate"]),
            endDate: FirestoreHelpers.toDate(data["endDate"]),
            plannedCosts: (data["plannedCosts"] as? [[String: Any]]).map { raw in
                raw.compactMap { item -> GroupPlannedCost? in
                    guard let id = item["id"] as? String,
                          let name = item["name"] as? String,
                          let amount = FirestoreHelpers.toDecimal(item["amount"]) else { return nil }
                    return GroupPlannedCost(
                        id: id,
                        name: name,
                        amount: amount,
                        dueDate: FirestoreHelpers.toDate(item["dueDate"]),
                        addedBy: item["addedBy"] as? String ?? ""
                    )
                }
            },
            simplifyDebts: data["simplifyDebts"] as? Bool
        )
    }

    func importSplitHistory(
        group: SplitGroup,
        expenses: [SplitExpense],
        settlements: [SplitSettlement]
    ) async throws {
        // The group first (rules validate consented roster on create)…
        try await createGroup(group)

        // …then history in batches of ≤450 writes, HISTORICAL dates intact.
        var writes: [(collection: String, id: String, data: [String: Any])] = []

        for expense in expenses {
            var payload: [String: Any] = [
                "description": expense.description,
                "amount": FirestoreHelpers.toFirestoreAmount(expense.amount, currencyCode: expense.currency),
                "currency": expense.currency,
                "paidBy": expense.paidBy,
                "participants": expense.participants,
                "splitAmounts": expense.splitAmounts.mapValues { FirestoreHelpers.toFirestoreAmount($0, currencyCode: expense.currency) },
                "createdBy": expense.createdBy,
                "createdAt": Timestamp(date: expense.createdAt),
                "settlementCurrency": expense.resolvedSettlementCurrency,
                "fxRateToSettlement": FirestoreHelpers.toFirestoreRate(expense.resolvedRate),
            ]
            if let groupId = expense.groupId { payload["groupId"] = groupId }
            writes.append(("splitExpenses", expense.id, payload))
        }
        for settlement in settlements {
            var payload: [String: Any] = [
                "fromUid": settlement.fromUid,
                "toUid": settlement.toUid,
                "amount": FirestoreHelpers.toFirestoreAmount(settlement.amount, currencyCode: settlement.currency),
                "currency": settlement.currency,
                "createdBy": settlement.createdBy,
                "createdAt": Timestamp(date: settlement.createdAt),
                "settlementCurrency": settlement.resolvedSettlementCurrency,
                "fxRateToSettlement": FirestoreHelpers.toFirestoreRate(settlement.resolvedRate),
            ]
            if let note = settlement.note { payload["note"] = note }
            if let groupId = settlement.groupId { payload["groupId"] = groupId }
            writes.append(("settlements", settlement.id, payload))
        }

        for chunk in stride(from: 0, to: writes.count, by: 450).map({ Array(writes[$0..<min($0 + 450, writes.count)]) }) {
            let batch = db.batch()
            for write in chunk {
                batch.setData(write.data, forDocument: db.collection(write.collection).document(write.id))
            }
            try await batch.commit()
        }
    }

    func mutedGroupIds(userId: String) async throws -> [String] {
        let doc = try await db.collection("users").document(userId).getDocument()
        return doc.data()?["mutedGroupIds"] as? [String] ?? []
    }

    func setGroupMuted(userId: String, groupId: String, muted: Bool) async throws {
        try await db.collection("users").document(userId).setData(
            ["mutedGroupIds": muted
                ? FieldValue.arrayUnion([groupId])
                : FieldValue.arrayRemove([groupId])],
            merge: true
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

    func updateGroup(_ group: SplitGroup, rosterChanged: Bool = true) async throws {
        // LEAN WRITE: only a roster change needs the expensive path — refetch
        // fresh member profiles, rewrite the whole memberNames map, and sync
        // friend edges. A preference/presentation edit (rename, budget, mute,
        // dates, simplify, planned costs) leaves the roster untouched, so we
        // skip the profile round-trip and don't rewrite memberUids/memberNames
        // at all (merge:true leaves the server's values in place). That turns
        // a mute toggle from "read every member's profile + rewrite the full
        // doc" into a tiny single-field write.
        var payload: [String: Any] = [
            "name": group.name,
            "updatedAt": FieldValue.serverTimestamp(),
        ]

        var profilesByUid: [String: SplitUserSnapshot] = [:]
        if rosterChanged {
            profilesByUid = try await userSnapshots(uids: group.memberUids)
            var memberNames = group.memberNames
            for uid in group.memberUids {
                if let profile = profilesByUid[uid] {
                    memberNames[uid] = profile.displayName
                }
            }
            payload["memberUids"] = group.memberUids
            payload["memberNames"] = memberNames
        }
        // Use FieldValue.delete() so clearing a field (e.g. removing a budget)
        // actually removes it rather than leaving a stale value.
        payload["currency"] = group.currency ?? FieldValue.delete()
        payload["coverEmoji"] = group.coverEmoji ?? FieldValue.delete()
        payload["coverPhotoURL"] = group.coverPhotoURL ?? FieldValue.delete()
        payload["budget"] = group.budget.map { FirestoreHelpers.toFirestoreNumber($0) } ?? FieldValue.delete()
        payload["kind"] = group.kindRawValue ?? FieldValue.delete()
        payload["startDate"] = group.startDate.map { Timestamp(date: $0) } ?? FieldValue.delete()
        payload["endDate"] = group.endDate.map { Timestamp(date: $0) } ?? FieldValue.delete()
        payload["simplifyDebts"] = group.simplifyDebts ?? FieldValue.delete()
        payload["plannedCosts"] = group.plannedCosts.map { costs in
            costs.map { cost -> [String: Any] in
                var raw: [String: Any] = [
                    "id": cost.id,
                    "name": cost.name,
                    "amount": FirestoreHelpers.toFirestoreNumber(cost.amount),
                    "addedBy": cost.addedBy,
                ]
                if let dueDate = cost.dueDate {
                    raw["dueDate"] = Timestamp(date: dueDate)
                }
                return raw
            }
        } ?? FieldValue.delete()

        try await db.collection("splitGroups").document(group.id).setData(payload, merge: true)

        // Friend-edge sync only matters when the roster changed (a newly
        // added member becomes a mutual friend). A preference edit skips this
        // entirely — no reads, no writes, no wasted round-trips.
        guard rosterChanged else { return }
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

        // Other users' name/photo come from publicProfiles — the ONLY user
        // data another signed-in person may read. The private users doc (with
        // currency, streaks, etc.) is owner-only and would 403 here.
        var snapshots: [String: SplitUserSnapshot] = [:]
        for chunk in stride(from: 0, to: uniqueUids.count, by: 10).map({ Array(uniqueUids[$0..<min($0 + 10, uniqueUids.count)]) }) {
            let snapshot = try await db.collection("publicProfiles")
                .whereField(FieldPath.documentID(), in: chunk)
                .getDocuments()
            for doc in snapshot.documents {
                let data = doc.data()
                snapshots[doc.documentID] = SplitUserSnapshot(
                    uid: doc.documentID,
                    displayName: data["displayName"] as? String ?? "Friend",
                    email: "",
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
