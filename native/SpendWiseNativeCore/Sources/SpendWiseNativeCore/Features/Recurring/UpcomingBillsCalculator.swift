import Foundation

public struct UpcomingBillsCalculator {
    private let calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    public func calculate(
        rules: [RecurringRule],
        from referenceDate: Date,
        daysAhead: Int = 30,
        skippedOccurrenceKeys: Set<String> = []
    ) -> [UpcomingBill] {
        guard daysAhead > 0 else { return [] }

        let start = dayStart(for: referenceDate)
        guard let end = calendar.date(byAdding: .day, value: daysAhead, to: start) else {
            return []
        }

        var result: [UpcomingBill] = []
        var dedupeKeys = Set<String>()

        for rule in rules where rule.isActive {
            guard rule.amount > .zero else { continue }
            guard var cursor = nextOccurrence(onOrAfter: start, for: rule) else { continue }

            while cursor <= end {
                let occurrenceKey = "\(rule.id):\(DayKeyFormatter.dayKey(for: cursor, calendar: calendar))"
                if skippedOccurrenceKeys.contains(occurrenceKey) {
                    guard let following = nextOccurrence(after: cursor, for: rule) else { break }
                    cursor = following
                    continue
                }
                if dedupeKeys.contains(occurrenceKey) {
                    guard let following = nextOccurrence(after: cursor, for: rule) else { break }
                    cursor = following
                    continue
                }
                dedupeKeys.insert(occurrenceKey)

                result.append(
                    UpcomingBill(
                        recurringRuleId: rule.id,
                        dueDate: cursor,
                        amount: rule.amount,
                        currency: rule.currency,
                        category: rule.category,
                        categoryId: rule.categoryId,
                        note: rule.note
                    )
                )

                guard let following = nextOccurrence(after: cursor, for: rule) else { break }
                cursor = following
            }
        }

        return result.sorted {
            if $0.dueDate == $1.dueDate {
                return $0.note.localizedCaseInsensitiveCompare($1.note) == .orderedAscending
            }
            return $0.dueDate < $1.dueDate
        }
    }

    private func dayStart(for date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    private func nextOccurrence(onOrAfter targetDate: Date, for rule: RecurringRule) -> Date? {
        let anchor = dayStart(for: rule.startDate)
        let target = dayStart(for: targetDate)

        if anchor >= target {
            return anchor
        }

        switch rule.frequency {
        case .daily:
            guard let dayDiff = calendar.dateComponents([.day], from: anchor, to: target).day else { return nil }
            let steps = max(dayDiff, 0)
            return calendar.date(byAdding: .day, value: steps, to: anchor)

        case .weekly:
            guard let dayDiff = calendar.dateComponents([.day], from: anchor, to: target).day else { return nil }
            let steps = max(0, Int(ceil(Double(dayDiff) / 7.0)))
            return calendar.date(byAdding: .day, value: steps * 7, to: anchor)

        case .monthly:
            return nextMonthlyOccurrence(onOrAfter: target, anchor: anchor)

        case .yearly:
            return nextYearlyOccurrence(onOrAfter: target, anchor: anchor)
        }
    }

    private func nextOccurrence(after currentDate: Date, for rule: RecurringRule) -> Date? {
        let current = dayStart(for: currentDate)

        switch rule.frequency {
        case .daily:
            return calendar.date(byAdding: .day, value: 1, to: current)

        case .weekly:
            return calendar.date(byAdding: .day, value: 7, to: current)

        case .monthly:
            guard let nextMonth = calendar.date(byAdding: .month, value: 1, to: current) else { return nil }
            let anchorDay = calendar.component(.day, from: rule.startDate)
            return clampedDate(year: calendar.component(.year, from: nextMonth), month: calendar.component(.month, from: nextMonth), day: anchorDay)

        case .yearly:
            guard let nextYear = calendar.date(byAdding: .year, value: 1, to: current) else { return nil }
            let anchorMonth = calendar.component(.month, from: rule.startDate)
            let anchorDay = calendar.component(.day, from: rule.startDate)
            return clampedDate(year: calendar.component(.year, from: nextYear), month: anchorMonth, day: anchorDay)
        }
    }

    private func nextMonthlyOccurrence(onOrAfter target: Date, anchor: Date) -> Date? {
        let anchorDay = calendar.component(.day, from: anchor)
        let targetYear = calendar.component(.year, from: target)
        let targetMonth = calendar.component(.month, from: target)

        guard let thisMonth = clampedDate(year: targetYear, month: targetMonth, day: anchorDay) else {
            return nil
        }

        if thisMonth >= target {
            return thisMonth
        }

        guard let nextMonthDate = calendar.date(byAdding: .month, value: 1, to: thisMonth) else {
            return nil
        }

        return clampedDate(
            year: calendar.component(.year, from: nextMonthDate),
            month: calendar.component(.month, from: nextMonthDate),
            day: anchorDay
        )
    }

    private func nextYearlyOccurrence(onOrAfter target: Date, anchor: Date) -> Date? {
        let anchorMonth = calendar.component(.month, from: anchor)
        let anchorDay = calendar.component(.day, from: anchor)
        let targetYear = calendar.component(.year, from: target)

        guard let thisYear = clampedDate(year: targetYear, month: anchorMonth, day: anchorDay) else {
            return nil
        }

        if thisYear >= target {
            return thisYear
        }

        return clampedDate(year: targetYear + 1, month: anchorMonth, day: anchorDay)
    }

    private func clampedDate(year: Int, month: Int, day: Int) -> Date? {
        var components = DateComponents()
        components.calendar = calendar
        components.year = year
        components.month = month
        components.day = 1
        guard let firstDay = calendar.date(from: components),
              let range = calendar.range(of: .day, in: .month, for: firstDay) else {
            return nil
        }

        components.day = min(day, range.count)
        return calendar.date(from: components)
    }
}
