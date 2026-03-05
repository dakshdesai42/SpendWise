import Foundation

struct WeeklyReview: Equatable {
    let total: Double
    let count: Int
    let change: Double
    let topCategory: ExpenseCategory
    let biggestExpense: Expense?
    let action: String

    var changePercent: String {
        if change == 0 { return "No change" }
        let sign = change > 0 ? "+" : ""
        return "\(sign)\(Int(change))%"
    }

    var isUp: Bool { change > 0 }
    var isDown: Bool { change < 0 }

    static func build(thisWeek: [Expense], previousWeek: [Expense]) -> WeeklyReview {
        let thisSpending = thisWeek.filter { $0.type != .income }
        let prevSpending = previousWeek.filter { $0.type != .income }

        let total = thisSpending.reduce(0) { $0 + $1.amount }
        let prevTotal = prevSpending.reduce(0) { $0 + $1.amount }
        let change = prevTotal > 0 ? ((total - prevTotal) / prevTotal) * 100 : 0

        // Top category
        var categoryTotals: [String: Double] = [:]
        for e in thisSpending {
            categoryTotals[e.category, default: 0] += e.amount
        }
        let topCategoryId = categoryTotals.max(by: { $0.value < $1.value })?.key ?? "other"
        let topCategory = Constants.expenseCategoryMap[topCategoryId] ?? Constants.expenseCategories.last!

        // Biggest expense
        let biggest = thisSpending.max(by: { $0.amount < $1.amount })

        // Action text
        let action: String
        if prevTotal == 0 && total > 0 {
            action = "First week tracked!"
        } else if change > 10 {
            action = "Try to cut back this week"
        } else if change < -10 {
            action = "Great job saving!"
        } else {
            action = "Spending on track"
        }

        return WeeklyReview(
            total: total,
            count: thisSpending.count,
            change: change,
            topCategory: topCategory,
            biggestExpense: biggest,
            action: action
        )
    }
}
