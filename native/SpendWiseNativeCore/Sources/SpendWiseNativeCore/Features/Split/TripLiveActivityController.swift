import Foundation
import SpendWiseShared
// Matches the gate on TripActivityAttributes — see the note there. ActivityKit
// imports on macOS but its `ActivityAttributes` protocol is unavailable, so
// `canImport` is the wrong question to ask. Both files must use the same
// condition or this one references a type that doesn't exist in the macOS
// slice.
#if os(iOS)
import ActivityKit

// MARK: - Trip Live Activity controller
//
// The app side of the Lock Screen trip card: start it from the group's
// menu, keep it honest as expenses land, end it when the trip closes (or
// the user removes it). One activity per group; starting a second trip
// replaces nothing — each group manages its own.
@MainActor
public enum TripLiveActivityController {
    public struct Snapshot {
        public let totalSpent: Decimal
        public let yourNet: Decimal
        public let currencyCode: String
        public let billCount: Int

        public init(totalSpent: Decimal, yourNet: Decimal, currencyCode: String, billCount: Int) {
            self.totalSpent = totalSpent
            self.yourNet = yourNet
            self.currencyCode = currencyCode
            self.billCount = billCount
        }

        var contentState: TripActivityAttributes.ContentState {
            .init(
                totalSpent: NSDecimalNumber(decimal: totalSpent).doubleValue,
                yourNet: NSDecimalNumber(decimal: yourNet).doubleValue,
                currencyCode: currencyCode,
                billCount: billCount
            )
        }
    }

    public static var isSupported: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    public static func isActive(groupId: String) -> Bool {
        activity(for: groupId) != nil
    }

    /// Pins the trip to the Lock Screen (no-op if already pinned — then
    /// it just refreshes).
    public static func start(
        groupId: String,
        groupName: String,
        coverEmoji: String? = nil,
        kindSymbol: String = "airplane",
        snapshot: Snapshot
    ) {
        if let existing = activity(for: groupId) {
            Task { await existing.update(ActivityContent(state: snapshot.contentState, staleDate: nil)) }
            return
        }
        let attributes = TripActivityAttributes(
            groupId: groupId,
            groupName: groupName,
            coverEmoji: coverEmoji,
            kindSymbol: kindSymbol
        )
        _ = try? Activity.request(
            attributes: attributes,
            content: ActivityContent(state: snapshot.contentState, staleDate: nil)
        )
    }

    /// Keeps a pinned trip's numbers honest. Quietly does nothing when the
    /// group isn't pinned.
    public static func syncIfActive(groupId: String, snapshot: Snapshot) {
        guard let existing = activity(for: groupId) else { return }
        Task { await existing.update(ActivityContent(state: snapshot.contentState, staleDate: nil)) }
    }

    public static func end(groupId: String) {
        guard let existing = activity(for: groupId) else { return }
        Task { await existing.end(nil, dismissalPolicy: .immediate) }
    }

    private static func activity(for groupId: String) -> Activity<TripActivityAttributes>? {
        Activity<TripActivityAttributes>.activities.first { $0.attributes.groupId == groupId }
    }
}
#endif
