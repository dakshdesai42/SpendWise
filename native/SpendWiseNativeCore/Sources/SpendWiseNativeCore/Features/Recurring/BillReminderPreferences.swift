import Foundation
import Observation

public enum BillReminderAuthorizationStatus: String, Equatable, Sendable {
    case unknown
    case notDetermined
    case authorized
    case provisional
    case denied

    public var isAuthorized: Bool {
        self == .authorized || self == .provisional
    }

    public var label: String {
        switch self {
        case .unknown:
            return "Checking notification access"
        case .notDetermined:
            return "Notification access not requested yet"
        case .authorized:
            return "Notifications allowed"
        case .provisional:
            return "Notifications allowed quietly"
        case .denied:
            return "Notifications are off for SpendWise"
        }
    }
}

public struct BillReminderPreferencesSnapshot: Equatable, Sendable {
    public let isEnabled: Bool
    public let daysAhead: Int

    public init(isEnabled: Bool, daysAhead: Int) {
        self.isEnabled = isEnabled
        self.daysAhead = min(max(daysAhead, 1), 21)
    }
}

@MainActor
@Observable
public final class BillReminderPreferencesStore {
    private enum Keys {
        static let isEnabled = "spendwise.billReminders.enabled"
        static let daysAhead = "spendwise.billReminders.daysAhead"
    }

    public var isEnabled: Bool {
        didSet { userDefaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    private var storedDaysAhead: Int

    public var daysAhead: Int {
        get { storedDaysAhead }
        set {
            let clamped = Self.clampedDaysAhead(newValue)
            guard storedDaysAhead != clamped else { return }
            storedDaysAhead = clamped
            userDefaults.set(clamped, forKey: Keys.daysAhead)
        }
    }

    public private(set) var authorizationStatus: BillReminderAuthorizationStatus = .unknown
    public private(set) var statusMessage: String?

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.isEnabled = userDefaults.object(forKey: Keys.isEnabled) as? Bool ?? false
        let configuredDays = userDefaults.object(forKey: Keys.daysAhead) as? Int ?? 7
        self.storedDaysAhead = Self.clampedDaysAhead(configuredDays)
    }

    public var snapshot: BillReminderPreferencesSnapshot {
        BillReminderPreferencesSnapshot(isEnabled: isEnabled, daysAhead: daysAhead)
    }

    public func updateAuthorizationStatus(_ status: BillReminderAuthorizationStatus, message: String? = nil) {
        authorizationStatus = status
        statusMessage = message
    }

    private static func clampedDaysAhead(_ value: Int) -> Int {
        min(max(value, 1), 21)
    }
}
