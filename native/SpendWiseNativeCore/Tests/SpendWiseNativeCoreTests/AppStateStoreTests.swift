import Testing
@testable import SpendWiseNativeCore

@MainActor
struct AppStateStoreTests {
    @Test func startsInAuthLoadingByDefault() {
        let store = AppStateStore()
        #expect(store.phase == .authLoading)
    }

    @Test func transitionsToReady() {
        let store = AppStateStore()
        store.setPhase(.ready)
        #expect(store.phase == .ready)
    }

    @Test func failureSetsErrorPhase() {
        let store = AppStateStore()
        store.fail("Network unavailable")
        #expect(store.phase == .error(message: "Network unavailable"))
    }
}
