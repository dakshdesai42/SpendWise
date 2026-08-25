import Foundation
import Testing
@testable import SpendWiseNativeCore

@Suite("App router")
@MainActor
struct AppRouterTests {

    @Test("Nothing is presented to begin with")
    func startsClosed() {
        let router = AppRouter()
        #expect(router.sheet == nil)
        #expect(!router.isPresentingSheet)
    }

    /// The invariant the whole type exists for. With one boolean per sheet,
    /// two could be true at once and SwiftUI would silently show one and
    /// drop the other.
    @Test("Only one sheet can ever be presented")
    func onlyOneSheetAtATime() {
        let router = AppRouter()

        for sheet in AppRouter.Sheet.allCases {
            router.present(sheet)
            let presented = AppRouter.Sheet.allCases.filter { router.isPresenting($0) }
            #expect(presented == [sheet])
        }
    }

    @Test("Presenting a second sheet replaces the first")
    func presentReplaces() {
        let router = AppRouter()
        router.present(.entryComposer)
        router.present(.tripComposer)

        #expect(router.sheet == .tripComposer)
        #expect(!router.isPresenting(.entryComposer))
    }

    /// The composer → trip composer handoff used to be "set this false, set
    /// that true" in one tick. Expressed as a replacement it cannot land in
    /// the state where neither is showing.
    @Test("A handoff between sheets never leaves nothing on screen")
    func handoffKeepsSomethingPresented() {
        let router = AppRouter()
        router.present(.entryComposer)

        router.dismiss(.entryComposer)
        router.present(.tripComposer)

        #expect(router.sheet == .tripComposer)
    }

    /// A dismissing sheet's `onDismiss` can run after its successor is up.
    /// Targeted dismissal has to ignore that.
    @Test("A stale dismissal cannot close the sheet that replaced it")
    func staleDismissIsIgnored() {
        let router = AppRouter()
        router.present(.entryComposer)
        router.present(.categories)

        // The entry composer's onDismiss, arriving late.
        router.dismiss(.entryComposer)

        #expect(router.sheet == .categories)
    }

    @Test("An untargeted dismissal closes whatever is up")
    func dismissAllClosesEverything() {
        let router = AppRouter()
        router.present(.bankConnections)

        router.dismiss()

        #expect(router.sheet == nil)
    }

    @Test("The isPresented binding round-trips")
    func setPresentedBehavesLikeABinding() {
        let router = AppRouter()

        router.setPresented(.walletImportInbox, true)
        #expect(router.isPresenting(.walletImportInbox))

        // SwiftUI writing false for a sheet that is no longer the one up
        // must not close the current one.
        router.present(.categories)
        router.setPresented(.walletImportInbox, false)
        #expect(router.sheet == .categories)

        router.setPresented(.categories, false)
        #expect(router.sheet == nil)
    }

    @Test("Deep links are consumed once, never twice")
    func deepLinksAreConsumedOnce() {
        let router = AppRouter()
        router.requestSplitGroup("g1")
        router.requestFriendInvite("friend-uid")

        #expect(router.consumePendingSplitGroup() == "g1")
        #expect(router.consumePendingSplitGroup() == nil)
        #expect(router.consumePendingFriendInvite() == "friend-uid")
        #expect(router.consumePendingFriendInvite() == nil)
    }

    /// Sheets used to survive a sign-out: the previous account's composer
    /// could still be on screen over the auth view.
    @Test("Sign-out clears navigation, sheets and pending links")
    func resetClearsEverything() {
        let router = AppRouter()
        router.selectedTab = 3
        router.present(.entryComposer)
        router.planSegmentRawValue = "bills"
        router.requestSplitGroup("g1")
        router.requestFriendInvite("uid")

        router.reset()

        #expect(router.selectedTab == 0)
        #expect(router.sheet == nil)
        #expect(router.planSegmentRawValue == nil)
        #expect(router.consumePendingSplitGroup() == nil)
        #expect(router.consumePendingFriendInvite() == nil)
    }
}
