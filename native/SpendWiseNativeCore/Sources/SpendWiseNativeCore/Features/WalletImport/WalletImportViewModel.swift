import Foundation
import Observation

// MARK: - WalletImportViewModel
//
// Drives the Apple Wallet review inbox. Transactions fetched from the
// service become `WalletImportCandidate`s; nothing touches the user's
// expenses until they approve a candidate (the host performs the actual
// write via its standard entry-submission path and reports success back).

@MainActor
@Observable
public final class WalletImportViewModel {
    public enum Status: Equatable, Sendable {
        /// Service missing or FinanceKit reports no data on this device.
        case unavailable
        /// User hasn't been asked for Wallet access yet.
        case needsAuthorization
        /// User declined Wallet access (re-enable in Settings → Privacy).
        case denied
        /// Connected; candidates reflect the latest sync.
        case ready
    }

    public private(set) var status: Status = .unavailable
    public private(set) var candidates: [WalletImportCandidate] = []
    public private(set) var isSyncing = false
    public private(set) var errorMessage: String?

    public var pendingCount: Int { candidates.count }

    private let service: WalletImportService?
    private let stateStore: WalletImportStateStore
    /// Per-user learned merchant→category model. When it has an opinion, it
    /// outranks the static MCC mapping — the user's own history beats the
    /// card network's taxonomy.
    private let categorySuggester: CategorySuggesting?
    /// First-ever sync looks back this many days; afterwards the persisted
    /// anchor (with a small overlap) bounds the window.
    private let initialLookbackDays: Int
    private let now: () -> Date

    public init(
        service: WalletImportService?,
        stateStore: WalletImportStateStore,
        categorySuggester: CategorySuggesting? = nil,
        initialLookbackDays: Int = 30,
        now: @escaping () -> Date = { Date() }
    ) {
        self.service = service
        self.stateStore = stateStore
        self.categorySuggester = categorySuggester
        self.initialLookbackDays = initialLookbackDays
        self.now = now
    }

    // MARK: - Sync

    /// Checks availability/authorization and pulls new transactions.
    /// Safe to call repeatedly (app foreground, inbox open).
    public func refresh(userId: String) async {
        guard !userId.isEmpty, let service else {
            status = .unavailable
            return
        }

        guard await service.availability() == .available else {
            status = .unavailable
            return
        }

        switch await service.authorizationStatus() {
        case .notDetermined:
            status = .needsAuthorization
            return
        case .denied:
            status = .denied
            return
        case .authorized:
            status = .ready
        }

        await fetchCandidates(userId: userId, service: service)
    }

    /// Presents the system consent flow, then syncs on success.
    public func connect(userId: String) async {
        guard let service else {
            status = .unavailable
            return
        }
        do {
            let authorization = try await service.requestAuthorization()
            switch authorization {
            case .authorized:
                status = .ready
                await fetchCandidates(userId: userId, service: service)
            case .denied:
                status = .denied
            case .notDetermined:
                status = .needsAuthorization
            }
        } catch {
            errorMessage = "SpendWise couldn't connect to Apple Wallet. Try again in a moment."
        }
    }

    private func fetchCandidates(userId: String, service: WalletImportService) async {
        // RE-ENTRANCY GUARD: the foreground sweep and the inbox's onAppear
        // can call refresh() in the same beat — overlapping fetches would
        // auto-file the same candidate twice before markHandled lands.
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        defer { isSyncing = false }

        let anchor = stateStore.syncAnchor(userId: userId)
        let since: Date?
        if let anchor {
            // Overlap the window by a day so late-booking transactions
            // around the anchor aren't missed; dedupe absorbs the overlap.
            since = anchor.addingTimeInterval(-86_400)
        } else {
            since = Calendar.current.date(byAdding: .day, value: -initialLookbackDays, to: now())
        }

        do {
            let transactions = try await service.transactions(since: since)
            let handled = stateStore.handledTransactionIds(userId: userId)
            candidates = transactions
                .filter { !handled.contains($0.id) }
                .sorted { $0.date > $1.date }
                .map { transaction in
                    var candidate = WalletImportCandidate(transaction: transaction)
                    // Learned suggestion outranks the MCC mapping (expenses
                    // only — refunds/deposits keep their semantic category).
                    if candidate.suggestedType == .expense,
                       let learned = categorySuggester?.suggestion(for: transaction.merchant, userId: userId) {
                        candidate = WalletImportCandidate(
                            transaction: transaction,
                            suggestedCategory: learned.categoryKey,
                            suggestedType: candidate.suggestedType
                        )
                    }
                    return candidate
                }
            stateStore.setSyncAnchor(now(), userId: userId)
            // AUTO-FILE: merchants the user has taught SpendWise get logged
            // straight to the ledger; only genuinely new ones wait in the inbox.
            await autoFileConfidentCandidates(userId: userId)
        } catch {
            errorMessage = "Couldn't load Apple Wallet transactions. Pull to refresh to try again."
        }
    }

    // MARK: - Auto-file

    /// User preference: purchases the learner recognizes with near-certainty
    /// are logged without review. Off by default — the inbox stays the
    /// default until the user opts in.
    public static func autoFileEnabled(userId: String) -> Bool {
        UserDefaults.standard.bool(forKey: "spendwise.wallet.autofile.\(userId)")
    }

    public static func setAutoFileEnabled(_ enabled: Bool, userId: String) {
        UserDefaults.standard.set(enabled, forKey: "spendwise.wallet.autofile.\(userId)")
    }

    /// Host-provided logging path (same one the inbox's Approve uses).
    public var autoFileHandler: ((ExpenseDraft) async -> Bool)?

    /// How many candidates the LAST sync filed automatically — the host
    /// surfaces this as one quiet toast.
    public private(set) var lastAutoFiledCount = 0

    /// Exact-merchant learner hits report 0.95 — this threshold means
    /// "the user has logged this exact merchant before".
    private static let autoFileConfidence = 0.9

    private func autoFileConfidentCandidates(userId: String) async {
        lastAutoFiledCount = 0
        guard Self.autoFileEnabled(userId: userId), let handler = autoFileHandler else { return }

        let confident = candidates.filter { candidate in
            guard candidate.suggestedType == .expense else { return false }
            guard let learned = categorySuggester?.suggestion(for: candidate.transaction.merchant, userId: userId) else { return false }
            return learned.confidence >= Self.autoFileConfidence
        }

        for candidate in confident {
            let filed = await handler(candidate.draft(categoryOverride: candidate.suggestedCategory))
            if filed {
                markHandled(candidate, userId: userId)
                lastAutoFiledCount += 1
            }
        }
    }

    // MARK: - Review actions

    /// Removes the candidate from the inbox and remembers it permanently so
    /// the next sync can't resurface it. Call after a successful approve, or
    /// directly for a dismissal.
    public func markHandled(_ candidate: WalletImportCandidate, userId: String) {
        stateStore.markHandled([candidate.id], userId: userId)
        candidates.removeAll { $0.id == candidate.id }
    }

    public func dismiss(_ candidate: WalletImportCandidate, userId: String) {
        markHandled(candidate, userId: userId)
    }

    public func dismissAll(userId: String) {
        stateStore.markHandled(Set(candidates.map(\.id)), userId: userId)
        candidates = []
    }
}
