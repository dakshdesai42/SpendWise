import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Live-merge contract
//
// The realtime tab merges each live query's fresh answer with docs the app
// already holds from OTHER sources (whole-room group pulls, offline-parked
// writes, optimistic inserts). This is the code most likely to break
// silently — a wrong merge either loses a bill or resurrects a deleted one.
// These pin every case, on the pure function the view model actually uses.

@MainActor
private func settlement(_ id: String, at seconds: TimeInterval, amount: Decimal = 10) -> SplitSettlement {
    SplitSettlement(
        id: id,
        fromUid: "me",
        toUid: "friend",
        amount: amount,
        currency: "USD",
        note: nil,
        groupId: nil,
        createdBy: "me",
        createdAt: Date(timeIntervalSince1970: seconds),
        settlementCurrency: "USD",
        fxRateToSettlement: 1
    )
}

@Suite("Live-merge contract")
@MainActor
struct LiveMergeTests {

    @Test("First delivery adopts the whole fresh set, newest first")
    func firstDeliveryAdopts() {
        let result = SplitViewModel.mergeLiveDelivery(
            fresh: [settlement("a", at: 100), settlement("b", at: 200)],
            existing: [],
            previouslyLiveIds: []
        )
        #expect(result.merged.map(\.id) == ["b", "a"])       // newest first
        #expect(result.liveIds == ["a", "b"])
    }

    @Test("A doc the live query stops delivering (deleted/de-scoped) vanishes")
    func deletionPropagates() {
        // 'a' and 'b' were both live last time; now the query only carries 'a'.
        let result = SplitViewModel.mergeLiveDelivery(
            fresh: [settlement("a", at: 100)],
            existing: [settlement("a", at: 100), settlement("b", at: 200)],
            previouslyLiveIds: ["a", "b"]
        )
        #expect(result.merged.map(\.id) == ["a"])            // 'b' is gone
        #expect(result.liveIds == ["a"])
    }

    @Test("A doc from ANOTHER source (never live) survives a delivery without it")
    func foreignDocSurvives() {
        // 'room' came from a whole-group pull; it was never in the user query,
        // so a user-query delivery that omits it must NOT delete it.
        let result = SplitViewModel.mergeLiveDelivery(
            fresh: [settlement("a", at: 100)],
            existing: [settlement("a", at: 100), settlement("room", at: 50)],
            previouslyLiveIds: ["a"]
        )
        #expect(Set(result.merged.map(\.id)) == ["a", "room"])
        #expect(result.liveIds == ["a"])                     // 'room' not adopted as live
    }

    @Test("Fresh wins on content for ids it re-delivers (edits land)")
    func freshWinsOnEdit() {
        let result = SplitViewModel.mergeLiveDelivery(
            fresh: [settlement("a", at: 100, amount: 99)],
            existing: [settlement("a", at: 100, amount: 10)],
            previouslyLiveIds: ["a"]
        )
        #expect(result.merged.count == 1)
        #expect(result.merged.first?.amount == 99)           // edited value, not stale
    }

    @Test("Optimistic insert not yet in the live set survives, then dedupes on confirm")
    func optimisticInsertSurvivesThenConfirms() {
        // Round 1: 'opt' was just inserted optimistically; a racing delivery
        // arrives WITHOUT it. It must not vanish.
        let round1 = SplitViewModel.mergeLiveDelivery(
            fresh: [settlement("a", at: 100)],
            existing: [settlement("a", at: 100), settlement("opt", at: 300)],
            previouslyLiveIds: ["a"]
        )
        #expect(Set(round1.merged.map(\.id)) == ["a", "opt"])

        // Round 2: the listener now delivers 'opt' too — it must collapse to
        // ONE doc, never double.
        let round2 = SplitViewModel.mergeLiveDelivery(
            fresh: [settlement("a", at: 100), settlement("opt", at: 300)],
            existing: round1.merged,
            previouslyLiveIds: round1.liveIds
        )
        #expect(round2.merged.map(\.id) == ["opt", "a"])
        #expect(round2.merged.filter { $0.id == "opt" }.count == 1)
    }

    @Test("An empty delivery clears exactly the previously-live docs, keeps foreign ones")
    func emptyDeliveryClearsOnlyLive() {
        let result = SplitViewModel.mergeLiveDelivery(
            fresh: [],
            existing: [settlement("a", at: 100), settlement("room", at: 50)],
            previouslyLiveIds: ["a"]
        )
        #expect(result.merged.map(\.id) == ["room"])         // live 'a' cleared, foreign kept
        #expect(result.liveIds.isEmpty)
    }
}
