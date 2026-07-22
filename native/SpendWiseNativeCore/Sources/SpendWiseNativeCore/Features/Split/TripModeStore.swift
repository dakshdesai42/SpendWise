import Foundation
import Observation

// MARK: - Trip Mode
//
// One trip at a time can be "active": the app leans toward it — Home grows
// a trip pulse, the add flow offers the trip first, the Live Activity pins
// it to the Lock Screen. Per-account (a shared phone never leaks one
// user's trip into another's Home), local-only (it's a device-side lens,
// not shared state — your travel buddy's phone doesn't care).
@MainActor
@Observable
public final class TripModeStore {
    public static let shared = TripModeStore()

    private let defaults: UserDefaults
    private var userId: String?
    public private(set) var activeGroupId: String?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var key: String? {
        userId.map { "spendwise.tripmode.active.\($0)" }
    }

    /// Attach to the signed-in account (nil on sign-out).
    public func configure(userId: String?) {
        self.userId = userId
        guard let key = userId.map({ "spendwise.tripmode.active.\($0)" }) else {
            activeGroupId = nil
            return
        }
        activeGroupId = defaults.string(forKey: key)
    }

    public func isActive(_ groupId: String) -> Bool {
        activeGroupId == groupId
    }

    /// Marks a trip active (or clears with nil).
    public func setActive(_ groupId: String?) {
        activeGroupId = groupId
        guard let key else { return }
        if let groupId {
            defaults.set(groupId, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    /// Clears only if the given group is the active one — safe to call from
    /// close/delete paths without stomping a different trip.
    public func clearIfActive(_ groupId: String) {
        guard activeGroupId == groupId else { return }
        setActive(nil)
    }
}

/// What Home's trip pulse shows — computed by the host from the Split
/// view model so the Dashboard stays decoupled from Split.
public struct TripPulseData: Equatable {
    public let groupId: String
    public let name: String
    public let totalSpent: Decimal
    public let yourNet: Decimal
    public let currencyCode: String
    public let billCount: Int

    public init(
        groupId: String,
        name: String,
        totalSpent: Decimal,
        yourNet: Decimal,
        currencyCode: String,
        billCount: Int
    ) {
        self.groupId = groupId
        self.name = name
        self.totalSpent = totalSpent
        self.yourNet = yourNet
        self.currencyCode = currencyCode
        self.billCount = billCount
    }
}
