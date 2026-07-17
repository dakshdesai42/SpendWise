import Foundation
import Observation
#if canImport(UserNotifications)
import UserNotifications
#endif

// MARK: - Daily "safe to spend" nudge
//
// A morning, behaviour-shaping notification: "You can spend ₹740 today and
// stay on track." It surfaces `safeToSpendToday` — already computed for the
// widget but never notified — turning the app from a rear-view ledger into a
// gentle daily guide. Mirrors EndOfDayReviewNotificationScheduler so it shares
// the app's notification conventions (opt-in, authorization handling, a single
// repeating calendar trigger, deep-link to the dashboard).

public struct SafeToSpendNudgePreferencesSnapshot: Equatable, Sendable {
    public let isEnabled: Bool
    public let hour: Int
    public let minute: Int

    public init(isEnabled: Bool, hour: Int = 9, minute: Int = 0) {
        self.isEnabled = isEnabled
        self.hour = hour
        self.minute = minute
    }
}

@MainActor
@Observable
public final class SafeToSpendNudgePreferencesStore {
    private enum Keys {
        static let isEnabled = "spendwise.safeToSpendNudge.enabled"
        static let hour = "spendwise.safeToSpendNudge.hour"
        static let minute = "spendwise.safeToSpendNudge.minute"
    }

    public var isEnabled: Bool {
        didSet { userDefaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    public var hour: Int {
        didSet { userDefaults.set(hour, forKey: Keys.hour) }
    }

    public var minute: Int {
        didSet { userDefaults.set(minute, forKey: Keys.minute) }
    }

    public private(set) var authorizationStatus: BudgetAlertAuthorizationStatus = .unknown
    public private(set) var statusMessage: String?

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.isEnabled = userDefaults.object(forKey: Keys.isEnabled) as? Bool ?? false
        self.hour = userDefaults.object(forKey: Keys.hour) as? Int ?? 9
        self.minute = userDefaults.object(forKey: Keys.minute) as? Int ?? 0
    }

    public var snapshot: SafeToSpendNudgePreferencesSnapshot {
        SafeToSpendNudgePreferencesSnapshot(
            isEnabled: isEnabled,
            hour: max(0, min(23, hour)),
            minute: max(0, min(59, minute))
        )
    }

    public func updateAuthorizationStatus(_ status: BudgetAlertAuthorizationStatus, message: String? = nil) {
        authorizationStatus = status
        statusMessage = message
    }
}

/// Input for the nudge — `safeToSpendToday` is the daily allowance the app
/// already derives for the widget snapshot.
public struct SafeToSpendSnapshot: Equatable, Sendable {
    public let safeToSpendToday: Decimal
    public let currencyCode: String
    /// True when the user is already past today's pace (allowance ≤ 0).
    public var isOverPace: Bool { safeToSpendToday <= 0 }

    public init(safeToSpendToday: Decimal, currencyCode: String) {
        self.safeToSpendToday = safeToSpendToday
        self.currencyCode = currencyCode
    }
}

#if canImport(UserNotifications)
public actor SafeToSpendNudgeScheduler {
    public static let shared = SafeToSpendNudgeScheduler()

    private let notificationCenter: UNUserNotificationCenter
    private let identifierPrefix = "spendwise.safe-to-spend-nudge"
    private let calendar: Calendar
    private let nowProvider: () -> Date

    public init(
        notificationCenter: UNUserNotificationCenter = .current(),
        calendar: Calendar = .current,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.notificationCenter = notificationCenter
        self.calendar = calendar
        self.nowProvider = nowProvider
    }

    public func authorizationStatus() async -> BudgetAlertAuthorizationStatus {
        let settings = await notificationCenter.notificationSettings()
        return mapAuthorizationStatus(settings.authorizationStatus)
    }

    public func requestAuthorizationIfNeeded() async -> BudgetAlertAuthorizationStatus {
        let currentStatus = await authorizationStatus()
        guard currentStatus == .notDetermined else { return currentStatus }
        do {
            let granted = try await notificationCenter.requestAuthorization(options: [.alert, .sound, .badge])
            return granted ? .authorized : .denied
        } catch {
            return .denied
        }
    }

    public func clearPendingNudges() async {
        let identifiers = await pendingIdentifiers()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    public func syncNudge(
        snapshot: SafeToSpendSnapshot,
        preferences: SafeToSpendNudgePreferencesSnapshot
    ) async {
        let identifiers = await pendingIdentifiers()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)

        guard preferences.isEnabled,
              (await authorizationStatus()).isAuthorized
        else {
            return
        }

        let fireDate = nextFireDate(hour: preferences.hour, minute: preferences.minute)
        let dateComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: false)
        let request = UNNotificationRequest(
            identifier: "\(identifierPrefix).next",
            content: buildContent(from: snapshot),
            trigger: trigger
        )
        try? await notificationCenter.add(request)
    }

    private func nextFireDate(hour: Int, minute: Int) -> Date {
        let now = nowProvider()
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = max(0, min(23, hour))
        components.minute = max(0, min(59, minute))
        let today = calendar.date(from: components) ?? now
        if today.timeIntervalSince(now) > 60 { return today }
        return calendar.date(byAdding: .day, value: 1, to: today) ?? now.addingTimeInterval(86_400)
    }

    private func buildContent(from snapshot: SafeToSpendSnapshot) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        if snapshot.isOverPace {
            content.title = "Easy does it today"
            content.body = "You're already past today's pace. Holding off keeps you on budget this month."
        } else {
            let amount = CurrencyFormatter.format(snapshot.safeToSpendToday, currencyCode: snapshot.currencyCode)
            content.title = "Safe to spend today"
            content.body = "You can spend \(amount) today and stay on track."
        }
        content.sound = .default
        content.threadIdentifier = identifierPrefix
        content.userInfo = [
            "route": "budget",
            "spendwiseNotificationType": "safeToSpendNudge",
            "destination": "dashboard"
        ]
        return content
    }

    private func pendingIdentifiers() async -> [String] {
        let requests = await notificationCenter.pendingNotificationRequests()
        return requests.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
    }

    private func mapAuthorizationStatus(_ status: UNAuthorizationStatus) -> BudgetAlertAuthorizationStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized: return .authorized
        case .provisional: return .provisional
        case .denied: return .denied
        case .ephemeral: return .provisional
        @unknown default: return .unknown
        }
    }
}
#endif
