import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Stub service

private final class WalletImportServiceStub: WalletImportService, @unchecked Sendable {
    var availabilityResult: WalletImportAvailability = .available
    var authorizationResult: WalletImportAuthorization = .authorized
    var requestAuthorizationResult: WalletImportAuthorization = .authorized
    var transactionsResult: [WalletTransaction] = []
    var transactionsError: Error?
    private(set) var lastSinceDate: Date?
    private(set) var requestAuthorizationCallCount = 0

    func availability() async -> WalletImportAvailability { availabilityResult }
    func authorizationStatus() async -> WalletImportAuthorization { authorizationResult }

    func requestAuthorization() async throws -> WalletImportAuthorization {
        requestAuthorizationCallCount += 1
        return requestAuthorizationResult
    }

    func transactions(since: Date?) async throws -> [WalletTransaction] {
        lastSinceDate = since
        if let transactionsError { throw transactionsError }
        return transactionsResult
    }
}

private func makeTransaction(
    id: String,
    merchant: String = "Merchant",
    amount: Decimal = 10,
    date: Date = Date(),
    mcc: Int? = 5812,
    kind: WalletTransaction.Kind = .purchase
) -> WalletTransaction {
    WalletTransaction(
        id: id, merchant: merchant, rawDescription: merchant.uppercased(),
        amount: amount, currencyCode: "USD", date: date,
        merchantCategoryCode: mcc, kind: kind
    )
}

// MARK: - Tests

@MainActor
struct WalletImportViewModelTests {
    @Test
    func refreshSurfacesNewTransactionsAsCandidates() async {
        let service = WalletImportServiceStub()
        service.transactionsResult = [
            makeTransaction(id: "a", date: Date(timeIntervalSince1970: 200)),
            makeTransaction(id: "b", date: Date(timeIntervalSince1970: 300))
        ]
        let vm = WalletImportViewModel(service: service, stateStore: InMemoryWalletImportStateStore())

        await vm.refresh(userId: "u1")

        #expect(vm.status == .ready)
        #expect(vm.pendingCount == 2)
        // Newest first
        #expect(vm.candidates.first?.id == "b")
    }

    @Test
    func refreshFiltersAlreadyHandledTransactions() async {
        let service = WalletImportServiceStub()
        service.transactionsResult = [makeTransaction(id: "a"), makeTransaction(id: "b")]
        let store = InMemoryWalletImportStateStore()
        store.markHandled(["a"], userId: "u1")
        let vm = WalletImportViewModel(service: service, stateStore: store)

        await vm.refresh(userId: "u1")

        #expect(vm.pendingCount == 1)
        #expect(vm.candidates.first?.id == "b")
    }

    @Test
    func dismissPersistsAcrossRefreshes() async {
        let service = WalletImportServiceStub()
        service.transactionsResult = [makeTransaction(id: "a")]
        let store = InMemoryWalletImportStateStore()
        let vm = WalletImportViewModel(service: service, stateStore: store)

        await vm.refresh(userId: "u1")
        #expect(vm.pendingCount == 1)

        vm.dismiss(vm.candidates[0], userId: "u1")
        #expect(vm.pendingCount == 0)

        await vm.refresh(userId: "u1")
        #expect(vm.pendingCount == 0)
    }

    @Test
    func missingServiceMeansUnavailable() async {
        let vm = WalletImportViewModel(service: nil, stateStore: InMemoryWalletImportStateStore())
        await vm.refresh(userId: "u1")
        #expect(vm.status == .unavailable)
    }

    @Test
    func authorizationStatesAreReflectedWithoutFetching() async {
        let service = WalletImportServiceStub()
        service.transactionsResult = [makeTransaction(id: "a")]

        service.authorizationResult = .notDetermined
        let vm = WalletImportViewModel(service: service, stateStore: InMemoryWalletImportStateStore())
        await vm.refresh(userId: "u1")
        #expect(vm.status == .needsAuthorization)
        #expect(vm.pendingCount == 0)

        service.authorizationResult = .denied
        await vm.refresh(userId: "u1")
        #expect(vm.status == .denied)
        #expect(vm.pendingCount == 0)
    }

    @Test
    func connectRequestsAuthorizationThenFetches() async {
        let service = WalletImportServiceStub()
        service.authorizationResult = .notDetermined
        service.requestAuthorizationResult = .authorized
        service.transactionsResult = [makeTransaction(id: "a")]
        let vm = WalletImportViewModel(service: service, stateStore: InMemoryWalletImportStateStore())

        await vm.connect(userId: "u1")

        #expect(service.requestAuthorizationCallCount == 1)
        #expect(vm.status == .ready)
        #expect(vm.pendingCount == 1)
    }

    @Test
    func firstSyncUsesInitialLookbackWindow() async {
        let service = WalletImportServiceStub()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let vm = WalletImportViewModel(
            service: service,
            stateStore: InMemoryWalletImportStateStore(),
            initialLookbackDays: 30,
            now: { now }
        )

        await vm.refresh(userId: "u1")

        let expected = Calendar.current.date(byAdding: .day, value: -30, to: now)
        #expect(service.lastSinceDate == expected)
    }

    @Test
    func subsequentSyncUsesAnchorWithOverlap() async {
        let service = WalletImportServiceStub()
        let store = InMemoryWalletImportStateStore()
        let firstNow = Date(timeIntervalSince1970: 1_700_000_000)
        let vm = WalletImportViewModel(service: service, stateStore: store, now: { firstNow })

        await vm.refresh(userId: "u1")
        await vm.refresh(userId: "u1")

        // Second sync anchors at the first sync time minus a one-day overlap.
        #expect(service.lastSinceDate == firstNow.addingTimeInterval(-86_400))
    }

    @Test
    func fetchErrorSetsMessageAndKeepsReadyStatus() async {
        let service = WalletImportServiceStub()
        service.transactionsError = NSError(domain: "test", code: 1)
        let vm = WalletImportViewModel(service: service, stateStore: InMemoryWalletImportStateStore())

        await vm.refresh(userId: "u1")

        #expect(vm.status == .ready)
        #expect(vm.errorMessage != nil)
        #expect(vm.pendingCount == 0)
    }

    @Test
    func markHandledRemovesCandidateAndPersists() async {
        let service = WalletImportServiceStub()
        service.transactionsResult = [makeTransaction(id: "a"), makeTransaction(id: "b")]
        let store = InMemoryWalletImportStateStore()
        let vm = WalletImportViewModel(service: service, stateStore: store)

        await vm.refresh(userId: "u1")
        let candidate = vm.candidates.first(where: { $0.id == "a" })!
        vm.markHandled(candidate, userId: "u1")

        #expect(vm.pendingCount == 1)
        #expect(store.handledTransactionIds(userId: "u1").contains("a"))
    }
}
