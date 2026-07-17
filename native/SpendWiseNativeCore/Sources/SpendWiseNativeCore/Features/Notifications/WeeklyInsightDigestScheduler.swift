import Foundation
import Observation
#if canImport(UserNotifications)
import UserNotifications
#endif

// MARK: - Weekly insight digest
//
// A proactive, written weekly recap — "the way a good accountant would text
// you." It reuses the sentences SpendWiseNoticedCalculator already produces for
// the in-app "SpendWise noticed" card and pushes the top few as one digest, so
// the intelligence reaches the user even when they don't open the app.
//
// Everything is on-device: the caller composes the ranked notice texts from
// already-loaded analytics and hands them here as plain strings, so this
// scheduler stays free of SwiftUI/model coupling and there are no server calls,
// LLM keys, or data leaving the phone. Mirrors SafeToSpendNudgeScheduler so it
// shares the app's notification conventions (opt-in, authorization handling,
// a single refreshed trigger, deep-link to the dashboard).

public struct WeeklyDigestPreferencesSnapshot: Equatable, Sendable {
    public let isEnabled: Bool
    /// 1 = Sunday ... 7 = Saturday (Gregorian), matching Calendar.weekday.
    public let weekday: Int
    public let hour: Int
    public let minute: Int

    public init(isEnabled: Bool, weekday: Int = 1, hour: Int = 19, minute: Int = 0) {
        self.isEnabled = isEnabled
        self.weekday = weekday
        self.hour = hour
        self.minute = minute
    }
}

@MainActor
@Observable
public final class WeeklyDigestPreferencesStore {
    private enum Keys {
        static let isEnabled = "spendwise.weeklyDigest.enabled"
        static let weekday = "spendwise.weeklyDigest.weekday"
        static let hour = "spendwise.weeklyDigest.hour"
        static let minute = "spendwise.weeklyDigest.minute"
    }

    public var isEnabled: Bool {
        didSet { userDefaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    public var weekday: Int {
        didSet { userDefaults.set(weekday, forKey: Keys.weekday) }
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
        self.weekday = userDefaults.object(forKey: Keys.weekday) as? Int ?? 1
        self.hour = userDefaults.object(forKey: Keys.hour) as? Int ?? 19
        self.minute = userDefaults.object(forKey: Keys.minute) as? Int ?? 0
    }

    public var snapshot: WeeklyDigestPreferencesSnapshot {
        WeeklyDigestPreferencesSnapshot(
            isEnabled: isEnabled,
            weekday: max(1, min(7, weekday)),
            hour: max(0, min(23, hour)),
            minute: max(0, min(59, minute))
        )
    }

    public func updateAuthorizationStatus(_ status: BudgetAlertAuthorizationStatus, message: String? = nil) {
        authorizationStatus = status
        statusMessage = message
    }
}

#if canImport(UserNotifications)
public actor WeeklyInsightDigestScheduler {
    public static let shared = WeeklyInsightDigestScheduler()

    private let notificationCenter: UNUserNotificationCenter
    private let identifierPrefix = "spendwise.weekly-insight-digest"
    private let calendar: Calendar
    private let nowProvider: () -> Date
    /// How many of the ranked notice lines go into one digest body. Two or
    /// three reads like a quick note; more becomes a wall of text.
    private let maxLines = 3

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

    public func clearPendingDigests() async {
        let identifiers = await pendingIdentifiers()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    /// Schedules the next weekly digest from the already-ranked notice lines.
    /// Re-called on every dashboard refresh, so the queued digest always
    /// reflects the most recent analytics (same refresh-on-open model the
    /// daily safe-to-spend nudge uses).
    public func syncDigest(
        noticeLines: [String],
        preferences: WeeklyDigestPreferencesSnapshot
    ) async {
        let identifiers = await pendingIdentifiers()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)

        let lines = noticeLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard preferences.isEnabled,
              !lines.isEmpty,
              (await authorizationStatus()).isAuthorized
        else {
            return
        }

        let fireDate = nextFireDate(
            weekday: preferences.weekday,
            hour: preferences.hour,
            minute: preferences.minute
        )
        let dateComponents = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: fireDate
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: false)
        let request = UNNotificationRequest(
            identifier: "\(identifierPrefix).next",
            content: buildContent(from: lines),
            trigger: trigger
        )
        try? await notificationCenter.add(request)
    }

    private func nextFireDate(weekday: Int, hour: Int, minute: Int) -> Date {
        let now = nowProvider()
        var components = DateComponents()
        components.weekday = max(1, min(7, weekday))
        components.hour = max(0, min(23, hour))
        components.minute = max(0, min(59, minute))
        // `nextDate` returns the upcoming occurrence; nudge one minute forward
        // so a digest scheduled exactly at the trigger minute doesn't resolve
        // to "now".
        let searchStart = now.addingTimeInterval(60)
        return calendar.nextDate(
            after: searchStart,
            matching: components,
            matchingPolicy: .nextTime
        ) ?? now.addingTimeInterval(7 * 86_400)
    }

    private func buildContent(from lines: [String]) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Your week in money"
        content.body = Array(lines.prefix(maxLines)).joined(separator: "\n")
        content.sound = .default
        content.threadIdentifier = identifierPrefix
        content.userInfo = [
            "route": "activity",
            "spendwiseNotificationType": "weeklyInsightDigest",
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
