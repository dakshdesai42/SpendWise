import Foundation
import Observation

// MARK: - AppRouter
//
// Where the app currently is: which tab, which sheet, which drill-down.
//
// This replaces a row of independent `@State private var showX = false`
// booleans in the host view. Independent booleans have a failure mode that
// is invisible until it bites: nothing stops two of them being true at once,
// and when that happens SwiftUI presents one sheet and silently discards the
// other — the user taps a button and nothing appears.
//
// Modelling presentation as ONE optional value makes that unrepresentable.
// Presenting a second sheet replaces the first rather than racing it, which
// is also what the old "dismiss this one, then show that one in the same
// tick" handoffs were trying to express.

@MainActor
@Observable
public final class AppRouter {

    /// Everything the app presents modally over the tab bar.
    public enum Sheet: String, Equatable, Identifiable, CaseIterable, Sendable {
        case firstLaunchOnboarding
        case entryComposer
        case tripComposer
        case walletImportInbox
        case bankConnections
        case splitwiseImport
        case categories

        public var id: String { rawValue }
    }

    // MARK: Tabs

    public var selectedTab: Int = 0

    // MARK: Modal presentation

    /// The one sheet currently presented, if any.
    public private(set) var sheet: Sheet?

    public var isPresentingSheet: Bool { sheet != nil }

    public func isPresenting(_ candidate: Sheet) -> Bool {
        sheet == candidate
    }

    /// Presents `next`, replacing whatever was presented before.
    public func present(_ next: Sheet) {
        sheet = next
    }

    /// Dismisses everything.
    public func dismiss() {
        sheet = nil
    }

    /// Dismisses `candidate` only if it is the sheet on screen.
    ///
    /// The distinction matters: a sheet's own `onDismiss` fires after the
    /// next sheet may already have been presented, and an unconditional
    /// dismiss there would close the new one.
    public func dismiss(_ candidate: Sheet) {
        guard sheet == candidate else { return }
        sheet = nil
    }

    /// Binding-friendly accessor for `.sheet(isPresented:)`. Setting false
    /// only dismisses when `candidate` is the sheet actually on screen.
    public func setPresented(_ candidate: Sheet, _ isPresented: Bool) {
        if isPresented {
            present(candidate)
        } else {
            dismiss(candidate)
        }
    }

    // MARK: Drill-downs
    //
    // Not sheets: these live inside a tab and can legitimately coexist with
    // a presented sheet.

    /// Nil = the Plan hub; a value = a drilled-in section. Untyped here so
    /// the router stays free of view types.
    public var planSegmentRawValue: String?

    /// A Split group the user should be taken to, from a notification or a
    /// deep link. Consumed once, by whoever handles it.
    public private(set) var pendingSplitGroupId: String?

    /// A friend-invite deep link awaiting explicit confirmation. Never acted
    /// on automatically: a crafted link must not silently make you request a
    /// stranger.
    public private(set) var pendingFriendInviteUid: String?

    public func requestSplitGroup(_ groupId: String?) {
        pendingSplitGroupId = groupId
    }

    /// Returns the pending group id and clears it, so a deep link cannot be
    /// handled twice by two observers.
    public func consumePendingSplitGroup() -> String? {
        defer { pendingSplitGroupId = nil }
        return pendingSplitGroupId
    }

    public func requestFriendInvite(_ uid: String?) {
        pendingFriendInviteUid = uid
    }

    public func consumePendingFriendInvite() -> String? {
        defer { pendingFriendInviteUid = nil }
        return pendingFriendInviteUid
    }

    // MARK: Lifecycle

    /// Sign-out: nothing from the previous session should survive.
    public func reset() {
        selectedTab = 0
        sheet = nil
        planSegmentRawValue = nil
        pendingSplitGroupId = nil
        pendingFriendInviteUid = nil
    }

    public init() {}
}
