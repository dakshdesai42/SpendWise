#if canImport(SwiftUI)
import Foundation

// MARK: - SpendWise Noticed
//
// Turns the Dashboard's already-computed analytics into ranked, human
// sentences — the one card that proves the app is paying attention:
//
//   "You can safely spend $18/day for the rest of June."
//   "You're spending 34% more on food than last month."
//   "Netflix and Spotify are due this week."
//
// Pure function over view-model state; the UI shows the top notice and
// cycles through the rest on tap. Priority order is deliberate: actionable
// pacing first, then surprises, then ambient observations.

public struct SpendWiseNotice: Identifiable, Equatable {
    public enum Kind: Equatable {
        case overBudget      // red — act now
        case budgetPressure  // orange — almost out
        case billDue         // orange — due today/tomorrow
        case pacing          // green — what you can do
        case categoryUp      // orange — heads up
        case categoryDown    // green — earned win
        case renewals        // cyan — coming soon
        case avoidable       // orange — reflection
        case topMerchant     // blue — observation
        case savingsRate     // green — earned win
        case splitOwedToYou  // blue — your social ledger
        case splitYouOwe     // orange — your social ledger
        case splitSettledUp  // green — squared up / all clear
    }

    /// Where tapping the notice's chevron takes the user.
    public enum Destination: Equatable {
        case splitTab
        case budgetTab
        case billsTab
        case insights
    }

    public let kind: Kind
    public let icon: String
    public let text: String
    public let destination: Destination?

    public var id: String { text }

    public init(kind: Kind, icon: String, text: String, destination: Destination? = nil) {
        self.kind = kind
        self.icon = icon
        self.text = text
        self.destination = destination
    }
}

public enum SpendWiseNoticedCalculator {
    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM"; return f
    }()

    public static func notices(
        budgetInsights: BudgetInsights?,
        monthOverMonthInsights: [MonthOverMonthInsight],
        upcomingBills: [UpcomingBill],
        avoidableSpendSummary: AvoidableSpendSummary?,
        merchantInsights: [MerchantInsight],
        monthlyRecap: MonthlyRecap?,
        currencyCode: String,
        isCurrentMonth: Bool,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [SpendWiseNotice] {
        var notices: [SpendWiseNotice] = []

        // 0. Budget pressure — the most urgent money state, ranked first.
        // (Used to be a separate banner card; folded in here so the
        // dashboard speaks with one voice instead of two cards repeating
        // the same number.)
        if isCurrentMonth, let insights = budgetInsights, insights.budget > 0 {
            if insights.progress >= 1.0 {
                let over = insights.spent - insights.budget
                notices.append(SpendWiseNotice(
                    kind: .overBudget,
                    icon: "exclamationmark.triangle.fill",
                    text: "Over budget by \(CurrencyFormatter.format(over, currencyCode: currencyCode)). Review your spending to get back on track.",
                    destination: .budgetTab
                ))
            } else if insights.progress >= 0.85 {
                notices.append(SpendWiseNotice(
                    kind: .budgetPressure,
                    icon: "gauge.open.with.lines.needle.67percent.and.arrowtriangle",
                    text: "\(Int((insights.progress * 100).rounded()))% of your budget is used — \(CurrencyFormatter.format(insights.remaining, currencyCode: currencyCode)) left. Tread carefully.",
                    destination: .budgetTab
                ))
            }
        }

        // 0.5 A bill due today or tomorrow outranks everything below.
        if isCurrentMonth, let next = upcomingBills.first {
            let days = calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: now),
                to: calendar.startOfDay(for: next.dueDate)
            ).day ?? 99
            if days >= 0 && days <= 1 {
                notices.append(SpendWiseNotice(
                    kind: .billDue,
                    icon: "clock.badge.exclamationmark.fill",
                    text: "\(next.cleanedMerchantName) (\(CurrencyFormatter.format(next.amount, currencyCode: next.currency))) is due \(days == 0 ? "today" : "tomorrow").",
                    destination: .billsTab
                ))
            }
        }

        // 1. Pacing — only meaningful for the live month.
        if isCurrentMonth,
           let insights = budgetInsights,
           insights.safeToSpendToday > 0 {
            let monthName = monthFormatter.string(from: now)
            notices.append(SpendWiseNotice(
                kind: .pacing,
                icon: "checkmark.shield.fill",
                text: "You can safely spend \(CurrencyFormatter.format(insights.safeToSpendToday, currencyCode: currencyCode))/day for the rest of \(monthName).",
                destination: .budgetTab
            ))
        }

        // 2. Biggest category move vs last month (up = heads-up, down = win).
        if let biggest = monthOverMonthInsights.first,
           let percent = biggest.percentChange.map({ Int(abs($0).rounded()) }),
           percent >= 10 {
            let label = CategoryIcon.displayLabel(for: biggest.category).lowercased()
            if biggest.direction == .up {
                notices.append(SpendWiseNotice(
                    kind: .categoryUp,
                    icon: "arrow.up.right.circle.fill",
                    text: "You're spending \(percent)% more on \(label) than last month.",
                    destination: .insights
                ))
            } else {
                notices.append(SpendWiseNotice(
                    kind: .categoryDown,
                    icon: "arrow.down.right.circle.fill",
                    text: "You're spending \(percent)% less on \(label) than last month.",
                    destination: .insights
                ))
            }
        }

        // 3. Bills due in the next 7 days.
        let weekAhead = upcomingBills.filter {
            let days = calendar.dateComponents([.day], from: now, to: $0.dueDate).day ?? 99
            return days >= 0 && days <= 7
        }
        if !weekAhead.isEmpty {
            let names = weekAhead.map(\.cleanedMerchantName)
            let text: String
            switch names.count {
            case 1:
                text = "\(names[0]) is due this week."
            case 2:
                text = "\(names[0]) and \(names[1]) are due this week."
            default:
                let total = weekAhead.reduce(Decimal.zero) { $0 + $1.amount }
                text = "\(names[0]), \(names[1]) and \(names.count - 2) more are due this week (\(CurrencyFormatter.format(total, currencyCode: currencyCode)))."
            }
            notices.append(SpendWiseNotice(kind: .renewals, icon: "calendar.badge.clock", text: text, destination: .billsTab))
        }

        // 4. Avoidable spend reflection.
        if let avoidable = avoidableSpendSummary,
           avoidable.totalAvoidable > 0,
           avoidable.avoidablePercentage >= 10 {
            notices.append(SpendWiseNotice(
                kind: .avoidable,
                icon: "scissors",
                text: "\(CurrencyFormatter.format(avoidable.totalAvoidable, currencyCode: currencyCode)) of this month's spending was avoidable — \(Int(avoidable.avoidablePercentage.rounded()))% of the total.",
                destination: .insights
            ))
        }

        // 5. Top merchant observation.
        if let top = merchantInsights.first, top.totalSpent > 0 {
            notices.append(SpendWiseNotice(
                kind: .topMerchant,
                icon: "storefront.fill",
                text: "Your top merchant this month is \(top.merchant) (\(CurrencyFormatter.format(top.totalSpent, currencyCode: currencyCode))).",
                destination: .insights
            ))
        }

        // 6. Savings rate win.
        if let rate = monthlyRecap?.savingsRate, rate >= 0.1 {
            notices.append(SpendWiseNotice(
                kind: .savingsRate,
                icon: "leaf.fill",
                text: "You've saved \(Int((rate * 100).rounded()))% of your income this month."
            ))
        }

        return notices
    }

    // MARK: - Split awareness

    /// Notices from the social ledger: debts that have been sitting for a
    /// while. Age = days since the oldest shared expense with that friend
    /// AFTER your last settlement together — i.e. how long the current debt
    /// has actually existed. At most one notice per direction (largest
    /// amount), and only once a debt is a week old; fresher debts are noise.
    public static func splitNotices(
        balances: [FriendBalance],
        expenses: [SplitExpense],
        settlements: [SplitSettlement],
        currentUid: String,
        currencyCode: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [SpendWiseNotice] {
        func debtAgeDays(friendUid: String) -> Int? {
            // Note: closure chains live in plain `let`s — Swift forbids
            // trailing closures inside a guard condition.
            let pairSettlements = settlements.filter { settlement in
                (settlement.fromUid == currentUid && settlement.toUid == friendUid)
                    || (settlement.fromUid == friendUid && settlement.toUid == currentUid)
            }
            let lastSettled = pairSettlements.map(\.createdAt).max() ?? Date.distantPast

            let openExpenseDates = expenses.filter { expense in
                expense.participants.contains(currentUid)
                    && expense.participants.contains(friendUid)
                    && expense.createdAt > lastSettled
            }.map(\.createdAt)

            guard let debtStart = openExpenseDates.min() else { return nil }
            return calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: debtStart),
                to: calendar.startOfDay(for: now)
            ).day
        }

        var notices: [SpendWiseNotice] = []

        if let owedToYou = balances.filter({ $0.netBalance > 0 }).max(by: { $0.netBalance < $1.netBalance }),
           let age = debtAgeDays(friendUid: owedToYou.friendUid), age >= 7 {
            notices.append(SpendWiseNotice(
                kind: .splitOwedToYou,
                icon: "person.2.fill",
                text: "\(owedToYou.displayName) has owed you \(CurrencyFormatter.format(owedToYou.netBalance, currencyCode: owedToYou.currency.isEmpty ? currencyCode : owedToYou.currency)) for \(age) days.",
                destination: .splitTab
            ))
        }

        if let youOwe = balances.filter({ $0.netBalance < 0 }).min(by: { $0.netBalance < $1.netBalance }),
           let age = debtAgeDays(friendUid: youOwe.friendUid), age >= 7 {
            notices.append(SpendWiseNotice(
                kind: .splitYouOwe,
                icon: "person.2.fill",
                text: "You've owed \(youOwe.displayName) \(CurrencyFormatter.format(-youOwe.netBalance, currencyCode: youOwe.currency.isEmpty ? currencyCode : youOwe.currency)) for \(age) days — settle up?",
                destination: .splitTab
            ))
        }

        // Beyond the single biggest aged debt above, surface the wider social
        // ledger: the satisfying "all clear" state, a recent settlement worth
        // celebrating, and how many people sit on each side of your balances.
        // (Counts stay currency-agnostic so multi-currency balances never get
        // summed into a meaningless total.)
        let owedToYouFriends = balances.filter { $0.netBalance >= 0.01 }
        let youOweFriends = balances.filter { $0.netBalance <= -0.01 }

        // 3. All settled up — only once there are tracked friends to be settled
        // with, so a brand-new user doesn't see a hollow "all clear".
        if !balances.isEmpty, owedToYouFriends.isEmpty, youOweFriends.isEmpty {
            notices.append(SpendWiseNotice(
                kind: .splitSettledUp,
                icon: "checkmark.seal.fill",
                text: "You're all settled up — no open balances with friends.",
                destination: .splitTab
            ))
        }

        // 4. A recent settlement is a small win worth echoing back.
        if let recent = settlements
            .filter({ $0.fromUid == currentUid || $0.toUid == currentUid })
            .max(by: { $0.createdAt < $1.createdAt }) {
            let daysAgo = calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: recent.createdAt),
                to: calendar.startOfDay(for: now)
            ).day ?? 99
            if daysAgo >= 0, daysAgo <= 3 {
                let counterpartUid = recent.fromUid == currentUid ? recent.toUid : recent.fromUid
                let name = balances.first(where: { $0.friendUid == counterpartUid })?.displayName ?? "a friend"
                let when = daysAgo == 0 ? "today" : (daysAgo == 1 ? "yesterday" : "\(daysAgo) days ago")
                notices.append(SpendWiseNotice(
                    kind: .splitSettledUp,
                    icon: "checkmark.circle.fill",
                    text: "You squared up with \(name) \(when).",
                    destination: .splitTab
                ))
            }
        }

        // 5. Breadth of the ledger — the aged-debt notices above only name one
        // person per direction; these say how many are on each side.
        if owedToYouFriends.count >= 2 {
            notices.append(SpendWiseNotice(
                kind: .splitOwedToYou,
                icon: "person.2.fill",
                text: "\(owedToYouFriends.count) friends owe you money right now.",
                destination: .splitTab
            ))
        }
        if youOweFriends.count >= 2 {
            notices.append(SpendWiseNotice(
                kind: .splitYouOwe,
                icon: "person.2.fill",
                text: "You owe money to \(youOweFriends.count) friends.",
                destination: .splitTab
            ))
        }

        return notices
    }
}
#endif
