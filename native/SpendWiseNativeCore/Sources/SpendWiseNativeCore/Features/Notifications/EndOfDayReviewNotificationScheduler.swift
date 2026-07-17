import Foundation
import Observation
#if canImport(UserNotifications)
import UserNotifications
#endif

public struct EndOfDayReviewPreferencesSnapshot: Equatable, Sendable {
    public let isEnabled: Bool
    public let hour: Int
    public let minute: Int

    public init(isEnabled: Bool, hour: Int = 20, minute: Int = 30) {
        self.isEnabled = isEnabled
        self.hour = hour
        self.minute = minute
    }
}

@MainActor
@Observable
public final class EndOfDayReviewPreferencesStore {
    private enum Keys {
        static let isEnabled = "spendwise.endOfDayReview.enabled"
        static let hour = "spendwise.endOfDayReview.hour"
        static let minute = "spendwise.endOfDayReview.minute"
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
        self.hour = userDefaults.object(forKey: Keys.hour) as? Int ?? 20
        self.minute = userDefaults.object(forKey: Keys.minute) as? Int ?? 30
    }

    public var snapshot: EndOfDayReviewPreferencesSnapshot {
        EndOfDayReviewPreferencesSnapshot(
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

public struct EndOfDayReviewSnapshot: Equatable, Sendable {
    public let expenseCount: Int
    public let totalSpent: Decimal
    public let currencyCode: String
    public let topCategoryName: String?
    public let topMerchantName: String?
    public let uncategorizedCount: Int
    public let possibleSplitCount: Int

    public init(
        expenseCount: Int,
        totalSpent: Decimal,
        currencyCode: String,
        topCategoryName: String? = nil,
        topMerchantName: String? = nil,
        uncategorizedCount: Int = 0,
        possibleSplitCount: Int = 0
    ) {
        self.expenseCount = expenseCount
        self.totalSpent = totalSpent
        self.currencyCode = currencyCode
        self.topCategoryName = topCategoryName
        self.topMerchantName = topMerchantName
        self.uncategorizedCount = uncategorizedCount
        self.possibleSplitCount = possibleSplitCount
    }
}

#if canImport(UserNotifications)
public actor EndOfDayReviewNotificationScheduler {
    public static let shared = EndOfDayReviewNotificationScheduler()

    private let notificationCenter: UNUserNotificationCenter
    private let identifierPrefix = "spendwise.end-of-day-review"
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

    public func clearPendingReviewNotifications() async {
        let identifiers = await pendingReviewIdentifiers()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    public func syncReviewNotification(
        snapshot: EndOfDayReviewSnapshot,
        preferences: EndOfDayReviewPreferencesSnapshot
    ) async {
        let identifiers = await pendingReviewIdentifiers()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: identifiers)

        guard preferences.isEnabled,
              (await authorizationStatus()).isAuthorized
        else {
            return
        }

        let fireDate = nextFireDate(hour: preferences.hour, minute: preferences.minute)
        let content = buildContent(from: snapshot)
        let dateComponents = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: fireDate
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: false)
        let request = UNNotificationRequest(
            identifier: "\(identifierPrefix).next",
            content: content,
            trigger: trigger
        )

        do {
            try await notificationCenter.add(request)
        } catch {
            return
        }
    }

    private func nextFireDate(hour: Int, minute: Int) -> Date {
        let now = nowProvider()
        let safeHour = max(0, min(23, hour))
        let safeMinute = max(0, min(59, minute))
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = safeHour
        components.minute = safeMinute

        let today = calendar.date(from: components) ?? now
        if today.timeIntervalSince(now) > 60 {
            return today
        }
        return calendar.date(byAdding: .day, value: 1, to: today) ?? now.addingTimeInterval(24 * 60 * 60)
    }

    private func buildContent(from snapshot: EndOfDayReviewSnapshot) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Did we miss anything today?"
        content.body = reviewBody(from: snapshot)
        content.sound = .default
        content.threadIdentifier = "spendwise.end-of-day-review"
        content.userInfo = [
            "route": "activity",
            "spendwiseNotificationType": "endOfDayReview",
            "destination": "activity"
        ]
        return content
    }

    private func reviewBody(from snapshot: EndOfDayReviewSnapshot) -> String {
        guard snapshot.expenseCount > 0 else {
            return "No expenses logged today. Add anything you paid for before the day gets fuzzy."
        }

        let total = CurrencyFormatter.format(snapshot.totalSpent, currencyCode: snapshot.currencyCode)
        var reviewBits: [String] = []

        if snapshot.uncategorizedCount > 0 {
            reviewBits.append(countText(snapshot.uncategorizedCount, singular: "uncategorized item", plural: "uncategorized items"))
        }
        if snapshot.possibleSplitCount > 0 {
            reviewBits.append(countText(snapshot.possibleSplitCount, singular: "split-looking item", plural: "split-looking items"))
        }

        if !reviewBits.isEmpty {
            return "You logged \(total) today. Review \(reviewBits.joined(separator: " and "))."
        }

        if let merchant = snapshot.topMerchantName {
            return "You logged \(total) today. Biggest spend: \(merchant). Quick review?"
        }

        if let category = snapshot.topCategoryName {
            return "You logged \(total) today. Top category: \(category). Quick review?"
        }

        let entryText = snapshot.expenseCount == 1 ? "1 expense" : "\(snapshot.expenseCount) expenses"
        return "You logged \(entryText) for \(total) today. Quick review?"
    }

    private func countText(_ count: Int, singular: String, plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }

    private func pendingReviewIdentifiers() async -> [String] {
        let requests = await notificationCenter.pendingNotificationRequests()
        return requests.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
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
}
#endif
