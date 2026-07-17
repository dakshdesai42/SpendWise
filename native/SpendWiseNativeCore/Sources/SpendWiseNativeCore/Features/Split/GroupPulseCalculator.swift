import Foundation

// MARK: - Group Pulse
//
// The group's vital signs, tailored to what the group is FOR. A trip and a
// flat share the same ledger mechanics but care about different numbers:
//
//   trip   → total · per person · per day · biggest single expense
//   home   → this month · vs last month · per person · total
//   couple → total · this month · biggest single expense
//   event  → total · per person · biggest single expense
//   other  → total · per person · this month
//
// All amounts are in the group's settlement currency (frozen-rate converted),
// and settlements are excluded — repayments aren't spending. The calculator
// returns raw decimals; the UI owns currency formatting.

public struct GroupPulseStat: Equatable, Sendable, Identifiable {
    public let id: String
    /// Short label above the value ("Per day").
    public let title: String
    /// The stat's amount, in the pulse's currency.
    public let amount: Decimal
    /// Optional secondary line ("5 days so far", "Villa").
    public let caption: String?

    public init(id: String, title: String, amount: Decimal, caption: String? = nil) {
        self.id = id
        self.title = title
        self.amount = amount
        self.caption = caption
    }
}

public struct GroupPulse: Equatable, Sendable {
    /// Settlement currency every stat is expressed in.
    public let currencyCode: String
    public let stats: [GroupPulseStat]

    public var isEmpty: Bool { stats.isEmpty }

    public static let empty = GroupPulse(currencyCode: "", stats: [])

    public init(currencyCode: String, stats: [GroupPulseStat]) {
        self.currencyCode = currencyCode
        self.stats = stats
    }
}

public enum GroupPulseCalculator {
    /// Builds the stat tiles for a group. Empty when the group has no
    /// expenses yet — the screen shows its empty state instead.
    public static func pulse(
        group: SplitGroup,
        expenses: [SplitExpense],
        fallbackCurrency: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> GroupPulse {
        let groupExpenses = expenses.filter { $0.groupId == group.id }
        let currency = (group.currency?.isEmpty == false) ? group.currency! : fallbackCurrency
        guard !groupExpenses.isEmpty else { return .empty }

        let total = groupExpenses.reduce(Decimal(0)) { $0 + $1.settlementAmount }
        let memberCount = max(1, group.memberUids.count)

        // Shared building blocks -------------------------------------------

        let totalStat = GroupPulseStat(
            id: "total",
            title: "Total spent",
            amount: total,
            caption: groupExpenses.count == 1 ? "1 expense" : "\(groupExpenses.count) expenses"
        )

        let perPersonStat = GroupPulseStat(
            id: "perPerson",
            title: "Per person",
            amount: rounded(total / Decimal(memberCount)),
            caption: memberCount == 1 ? "1 member" : "\(memberCount) members"
        )

        let biggest = groupExpenses.max { $0.settlementAmount < $1.settlementAmount }
        let biggestStat = biggest.map { expense in
            GroupPulseStat(
                id: "biggest",
                title: "Biggest",
                amount: expense.settlementAmount,
                caption: expense.description.isEmpty ? nil : expense.description
            )
        }

        // Trip: burn across the days the trip has actually spanned so far.
        let daySpan = spanInDays(of: groupExpenses, calendar: calendar)
        let perDayStat = GroupPulseStat(
            id: "perDay",
            title: "Per day",
            amount: rounded(total / Decimal(daySpan)),
            caption: daySpan == 1 ? "1 day so far" : "\(daySpan) days so far"
        )

        // Home/couple: the monthly rhythm.
        let thisMonth = monthTotal(of: groupExpenses, containing: now, calendar: calendar)
        let thisMonthStat = GroupPulseStat(
            id: "thisMonth",
            title: "This month",
            amount: thisMonth,
            caption: nil
        )
        let lastMonthStat: GroupPulseStat? = {
            guard let lastMonthDate = calendar.date(byAdding: .month, value: -1, to: now) else { return nil }
            let lastMonth = monthTotal(of: groupExpenses, containing: lastMonthDate, calendar: calendar)
            guard lastMonth > 0 else { return nil }
            let caption: String
            if thisMonth > lastMonth {
                caption = "spending up"
            } else if thisMonth < lastMonth {
                caption = "spending down"
            } else {
                caption = "same pace"
            }
            return GroupPulseStat(
                id: "lastMonth",
                title: "Last month",
                amount: lastMonth,
                caption: caption
            )
        }()

        // Kind-specific lineup ----------------------------------------------

        let stats: [GroupPulseStat?]
        switch group.kind {
        case .trip:
            stats = [totalStat, perPersonStat, perDayStat, biggestStat]
        case .home:
            stats = [thisMonthStat, lastMonthStat, perPersonStat, totalStat]
        case .couple:
            stats = [totalStat, thisMonthStat, biggestStat]
        case .event:
            stats = [totalStat, perPersonStat, biggestStat]
        case .other:
            stats = [totalStat, perPersonStat, thisMonthStat]
        }
        return GroupPulse(currencyCode: currency, stats: stats.compactMap { $0 })
    }

    // MARK: - Helpers

    /// Whole days between the earliest and latest expense, inclusive (a
    /// single-day trip is 1, not 0).
    static func spanInDays(of expenses: [SplitExpense], calendar: Calendar) -> Int {
        guard let first = expenses.map(\.createdAt).min(),
              let last = expenses.map(\.createdAt).max() else { return 1 }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: first),
            to: calendar.startOfDay(for: last)
        ).day ?? 0
        return max(1, days + 1)
    }

    /// Settlement-currency total of expenses falling in the same month as
    /// `reference`.
    static func monthTotal(
        of expenses: [SplitExpense],
        containing reference: Date,
        calendar: Calendar
    ) -> Decimal {
        expenses
            .filter { calendar.isDate($0.createdAt, equalTo: reference, toGranularity: .month) }
            .reduce(Decimal(0)) { $0 + $1.settlementAmount }
    }

    private static func rounded(_ value: Decimal) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, 2, .plain)
        return output
    }
}
