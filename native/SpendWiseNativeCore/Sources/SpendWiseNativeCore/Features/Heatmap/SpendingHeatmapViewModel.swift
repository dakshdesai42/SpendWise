import Foundation
import Observation

@MainActor
@Observable
public final class SpendingHeatmapViewModel {
    public private(set) var month: String
    public private(set) var heatmapData: MonthHeatmapData?
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public private(set) var selectedDay: DaySpending?

    @ObservationIgnored private var loadRequestID = 0
    @ObservationIgnored private var activeLoadTask: Task<Void, Never>?

    private let expensesService: ExpensesService
    private let calendar: Calendar

    public init(
        month: String = MonthKeyFormatter.monthKey(for: Date()),
        expensesService: ExpensesService,
        calendar: Calendar = .current
    ) {
        self.month = month
        self.expensesService = expensesService
        self.calendar = calendar
    }

    public func load(userId: String, homeCurrency: String = "USD") async {
        activeLoadTask?.cancel()
        activeLoadTask = nil
        loadRequestID += 1
        let requestID = loadRequestID

        isLoading = true
        errorMessage = nil

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if requestID == self.loadRequestID {
                    self.isLoading = false
                }
            }

            do {
                let expenses = try await self.expensesService.expenses(userId: userId, month: self.month)
                guard requestID == self.loadRequestID else { return }
                self.heatmapData = SpendingHeatmapCalculator.calculate(
                    expenses: expenses,
                    month: self.month,
                    homeCurrency: homeCurrency,
                    calendar: self.calendar
                )
            } catch {
                guard requestID == self.loadRequestID else { return }
                self.errorMessage = Self.userFacingMessage(from: error)
            }
        }
        activeLoadTask = task
        await task.value
    }

    public func selectDay(_ day: DaySpending?) {
        selectedDay = day
    }

    private static func userFacingMessage(from error: Error) -> String {
        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        // Classified on status codes, not on English words in
        // `localizedDescription` — which is localized, so the old substring
        // check silently stopped recognising connectivity failures the moment
        // the device was set to any other language.
        if BackendFailureClassifier.isTransient(error) {
            return "Heatmap is showing saved data. Pull to refresh when you're back online."
        }
        return fallback.isEmpty
            ? "Heatmap could not update. Try again in a moment."
            : fallback
    }

    public func moveToPreviousMonth() {
        if let previous = MonthKeyNavigator.previousMonth(from: month, calendar: calendar) {
            month = previous
            heatmapData = nil
            selectedDay = nil
        }
    }

    public func moveToNextMonth() {
        if let next = MonthKeyNavigator.nextMonth(from: month, calendar: calendar) {
            month = next
            heatmapData = nil
            selectedDay = nil
        }
    }

    /// Display label for the current month (e.g. "April 2026").
    public var monthDisplayLabel: String {
        guard let date = MonthKeyNavigator.date(from: month, calendar: calendar) else {
            return month
        }
        return Self.monthLabelFormatter(for: calendar).string(from: date)
    }

    /// Cached formatter per calendar. Avoids allocating a new DateFormatter on every body render.
    @ObservationIgnored private static var monthLabelFormatterCache: [Calendar: DateFormatter] = [:]

    private static func monthLabelFormatter(for calendar: Calendar) -> DateFormatter {
        if let cached = monthLabelFormatterCache[calendar] { return cached }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.dateFormat = "MMMM yyyy"
        monthLabelFormatterCache[calendar] = formatter
        return formatter
    }

    /// Whether the next-month button should be enabled (don't navigate past current month).
    public var canMoveToNextMonth: Bool {
        let currentMonth = MonthKeyFormatter.monthKey(for: Date(), calendar: calendar)
        return month < currentMonth
    }
}
