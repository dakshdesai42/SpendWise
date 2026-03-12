import Foundation
import Observation

public enum BudgetAlertAuthorizationStatus: String, Equatable, Sendable {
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

public struct BudgetAlertPreferencesSnapshot: Equatable, Sendable {
    public let isEnabled: Bool
    public let thresholdAlertsEnabled: Bool
    public let forecastAlertsEnabled: Bool

    public init(
        isEnabled: Bool,
        thresholdAlertsEnabled: Bool,
        forecastAlertsEnabled: Bool
    ) {
        self.isEnabled = isEnabled
        self.thresholdAlertsEnabled = thresholdAlertsEnabled
        self.forecastAlertsEnabled = forecastAlertsEnabled
    }
}

@MainActor
@Observable
public final class BudgetAlertPreferencesStore {
    private enum Keys {
        static let isEnabled = "spendwise.budgetAlerts.enabled"
        static let thresholdAlertsEnabled = "spendwise.budgetAlerts.threshold"
        static let forecastAlertsEnabled = "spendwise.budgetAlerts.forecast"
    }

    public var isEnabled: Bool {
        didSet { userDefaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    public var thresholdAlertsEnabled: Bool {
        didSet { userDefaults.set(thresholdAlertsEnabled, forKey: Keys.thresholdAlertsEnabled) }
    }

    public var forecastAlertsEnabled: Bool {
        didSet { userDefaults.set(forecastAlertsEnabled, forKey: Keys.forecastAlertsEnabled) }
    }

    public private(set) var authorizationStatus: BudgetAlertAuthorizationStatus = .unknown
    public private(set) var statusMessage: String?

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.isEnabled = userDefaults.object(forKey: Keys.isEnabled) as? Bool ?? false
        self.thresholdAlertsEnabled = userDefaults.object(forKey: Keys.thresholdAlertsEnabled) as? Bool ?? true
        self.forecastAlertsEnabled = userDefaults.object(forKey: Keys.forecastAlertsEnabled) as? Bool ?? true
        self.statusMessage = nil
    }

    public var snapshot: BudgetAlertPreferencesSnapshot {
        BudgetAlertPreferencesSnapshot(
            isEnabled: isEnabled,
            thresholdAlertsEnabled: thresholdAlertsEnabled,
            forecastAlertsEnabled: forecastAlertsEnabled
        )
    }

    public var isAuthorized: Bool {
        authorizationStatus.isAuthorized
    }

    public func updateAuthorizationStatus(_ status: BudgetAlertAuthorizationStatus, message: String? = nil) {
        authorizationStatus = status
        statusMessage = message
    }
}
