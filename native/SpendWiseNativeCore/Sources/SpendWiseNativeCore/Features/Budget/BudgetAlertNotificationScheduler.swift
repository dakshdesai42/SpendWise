#if canImport(UserNotifications)
import Foundation
import UserNotifications

public actor BudgetAlertNotificationScheduler {
    public static let shared = BudgetAlertNotificationScheduler()

    private let notificationCenter: UNUserNotificationCenter
    private let userDefaults: UserDefaults
    private let identifierPrefix = "spendwise.budget-alert"

    public init(
        notificationCenter: UNUserNotificationCenter = .current(),
        userDefaults: UserDefaults = .standard
    ) {
        self.notificationCenter = notificationCenter
        self.userDefaults = userDefaults
    }

    public func authorizationStatus() async -> BudgetAlertAuthorizationStatus {
        let settings = await notificationCenter.notificationSettings()
        return mapAuthorizationStatus(settings.authorizationStatus)
    }

    public func requestAuthorizationIfNeeded() async -> BudgetAlertAuthorizationStatus {
        let currentStatus = await authorizationStatus()
        guard currentStatus == .notDetermined else {
            return currentStatus
        }

        do {
            let granted = try await notificationCenter.requestAuthorization(options: [.alert, .sound, .badge])
            return granted ? .authorized : .denied
        } catch {
            return .denied
        }
    }

    public func clearPendingBudgetAlerts() async {
        let identifiers = await pendingBudgetAlertIdentifiers()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    public func syncAlerts(
        month: String,
        currencyCode: String,
        insights: BudgetInsights?,
        preferences: BudgetAlertPreferencesSnapshot
    ) async {
        let identifiers = await pendingBudgetAlertIdentifiers()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)

        guard preferences.isEnabled,
              let insights,
              insights.budget > .zero,
              (await authorizationStatus()).isAuthorized
        else {
            return
        }

        let currentIdentifiers = alertIdentifiers(for: month)

        if preferences.thresholdAlertsEnabled {
            if insights.progress >= 1 {
                await scheduleAlert(
                    id: currentIdentifiers[2],
                    sentKey: sentToken(kind: "over-budget", month: month),
                    title: "You're over budget",
                    body: "You've spent \(CurrencyFormatter.format(insights.spent, currencyCode: currencyCode)) against \(CurrencyFormatter.format(insights.budget, currencyCode: currencyCode))."
                )
            } else if insights.progress >= 0.8 {
                await scheduleAlert(
                    id: currentIdentifiers[0],
                    sentKey: sentToken(kind: "eighty-percent", month: month),
                    title: "You've spent 80% of your budget",
                    body: "You're at \(CurrencyFormatter.format(insights.spent, currencyCode: currencyCode)) of \(CurrencyFormatter.format(insights.budget, currencyCode: currencyCode)). Safe today: \(CurrencyFormatter.format(insights.safeToSpendToday, currencyCode: currencyCode))."
                )
            }
        }

        if preferences.forecastAlertsEnabled, insights.isProjectedToOverspend {
            await scheduleAlert(
                id: currentIdentifiers[1],
                sentKey: sentToken(kind: "forecast", month: month),
                title: "You're projected to go over",
                body: "At this pace you'll finish near \(CurrencyFormatter.format(insights.projectedMonthEndSpend, currencyCode: currencyCode)), about \(CurrencyFormatter.format(insights.projectedOverage, currencyCode: currencyCode)) over budget."
            )
        }
    }

    private func scheduleAlert(id: String, sentKey: String, title: String, body: String) async {
        guard !userDefaults.bool(forKey: sentKey) else { return }

        let content = UNMutableNotificationContent()
        content.userInfo["route"] = "budget"
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: id,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        )

        do {
            try await notificationCenter.add(request)
            userDefaults.set(true, forKey: sentKey)
        } catch {
            return
        }
    }

    private func sentToken(kind: String, month: String) -> String {
        "\(identifierPrefix).sent.\(kind).\(month)"
    }

    private func alertIdentifiers(for month: String?) -> [String] {
        let suffix = month ?? "current"
        return [
            "\(identifierPrefix).eighty.\(suffix)",
            "\(identifierPrefix).forecast.\(suffix)",
            "\(identifierPrefix).over.\(suffix)"
        ]
    }

    private func mapAuthorizationStatus(_ status: UNAuthorizationStatus) -> BudgetAlertAuthorizationStatus {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .authorized:
            return .authorized
        case .provisional:
            return .provisional
        case .denied:
            return .denied
        case .ephemeral:
            return .provisional
        @unknown default:
            return .unknown
        }
    }

    private func pendingBudgetAlertIdentifiers() async -> [String] {
        let requests = await notificationCenter.pendingNotificationRequests()
        return requests.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
    }
}
#endif
