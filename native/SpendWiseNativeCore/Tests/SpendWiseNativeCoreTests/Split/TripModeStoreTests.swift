import Foundation
import Testing
@testable import SpendWiseNativeCore

@Suite("Trip Mode store")
@MainActor
struct TripModeStoreTests {

    private func makeStore() -> (TripModeStore, UserDefaults) {
        let suite = UserDefaults(suiteName: "trip-mode-tests-\(UUID().uuidString)")!
        return (TripModeStore(defaults: suite), suite)
    }

    @Test("Active trip persists per user and survives reconfigure")
    func persistsPerUser() {
        let (store, defaults) = makeStore()
        store.configure(userId: "alice")
        store.setActive("goa")
        #expect(store.isActive("goa"))

        // Same account, fresh store (relaunch) — the trip is still active.
        let rehydrated = TripModeStore(defaults: defaults)
        rehydrated.configure(userId: "alice")
        #expect(rehydrated.activeGroupId == "goa")
    }

    @Test("Another account never inherits the trip")
    func accountsAreIsolated() {
        let (store, _) = makeStore()
        store.configure(userId: "alice")
        store.setActive("goa")

        store.configure(userId: "bob")
        #expect(store.activeGroupId == nil)

        store.configure(userId: "alice")
        #expect(store.activeGroupId == "goa")
    }

    @Test("Sign-out clears the in-memory trip")
    func signOutClears() {
        let (store, _) = makeStore()
        store.configure(userId: "alice")
        store.setActive("goa")
        store.configure(userId: nil)
        #expect(store.activeGroupId == nil)
    }

    @Test("clearIfActive only clears the matching trip")
    func clearIsScoped() {
        let (store, _) = makeStore()
        store.configure(userId: "alice")
        store.setActive("goa")

        store.clearIfActive("paris")
        #expect(store.activeGroupId == "goa")

        store.clearIfActive("goa")
        #expect(store.activeGroupId == nil)
    }
}
