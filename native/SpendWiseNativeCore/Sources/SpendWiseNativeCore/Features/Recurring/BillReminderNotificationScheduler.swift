#if canImport(UserNotifications)
import Foundation
import UserNotifications

public struct BillReminderPayload: Codable, Equatable, Sendable {
    public let userId: String
    public let recurringRuleId: String
    public let dueDateISO8601: String
    public let amountDecimalString: String
    public let currencyCode: String
    public let category: String
    public let note: String

    public init(
        userId: String,
        recurringRuleId: String,
        dueDateISO8601: String,
        amountDecimalString: String,
        currencyCode: String,
        category: String,
        note: String
    ) {
        self.userId = userId
        self.recurringRuleId = recurringRuleId
        self.dueDateISO8601 = dueDateISO8601
        self.amountDecimalString = amountDecimalString
        self.currencyCode = currencyCode
        self.category = category
        self.note = note
    }

    public init(userId: String, bill: UpcomingBill) {
        let formatter = ISO8601DateFormatter()
        self.init(
            userId: userId,
            recurringRuleId: bill.recurringRuleId,
            dueDateISO8601: formatter.string(from: bill.dueDate),
            amountDecimalString: NSDecimalNumber(decimal: bill.amount).stringValue,
            currencyCode: bill.currency,
            category: bill.category,
            note: bill.note
        )
    }

    public var dueDate: Date? {
        ISO8601DateFormatter().date(from: dueDateISO8601)
    }

    public var amount: Decimal? {
        Decimal(string: amountDecimalString)
    }

    public func toUpcomingBill() -> UpcomingBill? {
        guard let dueDate, let amount else { return nil }
        return UpcomingBill(
            recurringRuleId: recurringRuleId,
            dueDate: dueDate,
            amount: amount,
            currency: currencyCode,
            category: category,
            note: note
        )
    }
}

public actor BillReminderNotificationScheduler {
    public static let shared = BillReminderNotificationScheduler()

    public static let categoryIdentifier = "spendwise.bill-reminder"
    public static let markPaidActionIdentifier = "spendwise.bill-reminder.mark-paid"
    public static let snoozeActionIdentifier = "spendwise.bill-reminder.snooze"
    public static let skipMonthActionIdentifier = "spendwise.bill-reminder.skip-month"

    private let notificationCenter: UNUserNotificationCenter
    private let calendar: Calendar
    private let identifierPrefix = "spendwise.bill-reminder.alert"
    private let payloadTypeKey = "spendwiseNotificationType"
    private let payloadTypeValue = "billReminder"

    public init(
        notificationCenter: UNUserNotificationCenter = .current(),
        calendar: Calendar = .current
    ) {
        self.notificationCenter = notificationCenter
        self.calendar = calendar
    }

    public func configureCategories() {
        let markPaid = UNNotificationAction(
            identifier: Self.markPaidActionIdentifier,
            title: "Mark Paid",
            options: []
        )
        let snooze = UNNotificationAction(
            identifier: Self.snoozeActionIdentifier,
            title: "Snooze 1 Day",
            options: []
        )
        let skipMonth = UNNotificationAction(
            identifier: Self.skipMonthActionIdentifier,
            title: "Skip This Month",
            options: [.destructive]
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryIdentifier,
            actions: [markPaid, snooze, skipMonth],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        notificationCenter.setNotificationCategories([category])
    }

    public func authorizationStatus() async -> BillReminderAuthorizationStatus {
        let settings = await notificationCenter.notificationSettings()
        return mapAuthorizationStatus(settings.authorizationStatus)
    }

    public func requestAuthorizationIfNeeded() async -> BillReminderAuthorizationStatus {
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

    public func clearPendingReminders() async {
        let ids = await pendingReminderIdentifiers()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: ids)
    }

    public func syncReminders(
        userId: String,
        bills: [UpcomingBill],
        preferences: BillReminderPreferencesSnapshot,
        now: Date = Date()
    ) async {
        let ids = await pendingReminderIdentifiers()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: ids)

        guard preferences.isEnabled, (await authorizationStatus()).isAuthorized else {
            return
        }

        guard !bills.isEmpty else { return }

        let cutoffDate = calendar.date(byAdding: .day, value: preferences.daysAhead, to: now) ?? now

        for bill in bills {
            guard bill.dueDate >= now, bill.dueDate <= cutoffDate else { continue }
            let payload = BillReminderPayload(userId: userId, bill: bill)
            await scheduleReminder(for: payload, at: reminderDate(for: bill.dueDate, now: now))
        }
    }

    public func scheduleSnoozedReminder(for payload: BillReminderPayload, hours: Int = 24) async {
        let interval = max(Double(hours) * 3600, 60)
        await scheduleReminder(for: payload, after: interval)
    }

    public func payload(from userInfo: [AnyHashable: Any]) -> BillReminderPayload? {
        guard let rawType = userInfo[payloadTypeKey] as? String, rawType == payloadTypeValue else {
            return nil
        }

        guard
            let userId = userInfo["userId"] as? String,
            let recurringRuleId = userInfo["recurringRuleId"] as? String,
            let dueDateISO8601 = userInfo["dueDateISO8601"] as? String,
            let amountDecimalString = userInfo["amountDecimalString"] as? String,
            let currencyCode = userInfo["currencyCode"] as? String,
            let category = userInfo["category"] as? String,
            let note = userInfo["note"] as? String
        else {
            return nil
        }

        return BillReminderPayload(
            userId: userId,
            recurringRuleId: recurringRuleId,
            dueDateISO8601: dueDateISO8601,
            amountDecimalString: amountDecimalString,
            currencyCode: currencyCode,
            category: category,
            note: note
        )
    }

    private func reminderDate(for dueDate: Date, now: Date) -> Date {
        let dueDay = calendar.startOfDay(for: dueDate)
        guard var reminder = calendar.date(byAdding: .hour, value: 9, to: dueDay) else {
            return now.addingTimeInterval(5)
        }
        if reminder <= now {
            reminder = now.addingTimeInterval(5)
        }
        return reminder
    }

    private func scheduleReminder(for payload: BillReminderPayload, at date: Date) async {
        let identifier = notificationIdentifier(for: payload, suffix: "default")
        let content = buildContent(for: payload)
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)

        do {
            try await notificationCenter.add(request)
        } catch {
            return
        }
    }

    private func scheduleReminder(for payload: BillReminderPayload, after timeInterval: TimeInterval) async {
        let identifier = notificationIdentifier(for: payload, suffix: "snooze")
        let content = buildContent(for: payload)
        content.subtitle = "Snoozed reminder"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(timeInterval, 60), repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)

        do {
            try await notificationCenter.add(request)
        } catch {
            return
        }
    }

    private func buildContent(for payload: BillReminderPayload) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Upcoming Bill"

        let amount = payload.amount.map {
            formattedAmount(from: $0, currencyCode: payload.currencyCode)
        } ?? payload.amountDecimalString
        let dueDateText: String
        if let dueDate = payload.dueDate {
            let formatter = DateFormatter()
            formatter.dateFormat = "MMM d"
            dueDateText = formatter.string(from: dueDate)
        } else {
            dueDateText = "soon"
        }

        content.body = "\(payload.note) is due \(dueDateText) for \(amount)."
        content.sound = .default
        content.categoryIdentifier = Self.categoryIdentifier
        content.userInfo = [
            "route": "bills",
            payloadTypeKey: payloadTypeValue,
            "userId": payload.userId,
            "recurringRuleId": payload.recurringRuleId,
            "dueDateISO8601": payload.dueDateISO8601,
            "amountDecimalString": payload.amountDecimalString,
            "currencyCode": payload.currencyCode,
            "category": payload.category,
            "note": payload.note,
        ]
        return content
    }

    private func notificationIdentifier(for payload: BillReminderPayload, suffix: String) -> String {
        let dayKey = payload.dueDate
            .map { DayKeyFormatter.dayKey(for: $0, calendar: calendar) } ?? payload.dueDateISO8601
        return "\(identifierPrefix).\(payload.userId).\(payload.recurringRuleId).\(dayKey).\(suffix)"
    }

    private func formattedAmount(from amount: Decimal, currencyCode: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: amount))
            ?? "\(currencyCode) \(NSDecimalNumber(decimal: amount).stringValue)"
    }

    private func pendingReminderIdentifiers() async -> [String] {
        let requests = await notificationCenter.pendingNotificationRequests()
        return requests.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
    }

    private func mapAuthorizationStatus(_ status: UNAuthorizationStatus) -> BillReminderAuthorizationStatus {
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
