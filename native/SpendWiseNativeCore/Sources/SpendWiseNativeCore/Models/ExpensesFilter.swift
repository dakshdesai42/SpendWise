import Foundation

public enum ExpensesFilter: Equatable, Sendable {
    case all
    case recurring
    case expenses
    case income
    case category(String)

    public var label: String {
        switch self {
        case .all: return "TOTAL SPENT"
        case .recurring: return "RECURRING SPENT"
        case .expenses: return "EXPENSES"
        case .income: return "INCOME"
        case .category(let key):
            let displayName = CategoryIcon.displayLabel(for: key)
            return "\(displayName.uppercased()) SPENT"
        }
    }
}

/// Primary type filter shown as a 3-way switch.
public enum ExpensesTypeFilter: String, CaseIterable, Equatable, Sendable {
    case all = "All"
    case expenses = "Expenses"
    case income = "Income"
}

/// Advanced filters that live behind the "Filters" sheet.
public struct AdvancedExpensesFilter: Equatable, Sendable {
    public var category: String?
    public var recurringOnly: Bool
    public var minimumAmountText: String
    public var maximumAmountText: String

    public init(
        category: String? = nil,
        recurringOnly: Bool = false,
        minimumAmountText: String = "",
        maximumAmountText: String = ""
    ) {
        self.category = category
        self.recurringOnly = recurringOnly
        self.minimumAmountText = minimumAmountText
        self.maximumAmountText = maximumAmountText
    }

    public var isActive: Bool {
        category != nil || recurringOnly || !minimumAmountText.isEmpty || !maximumAmountText.isEmpty
    }

    public var activeCount: Int {
        var count = 0
        if category != nil { count += 1 }
        if recurringOnly { count += 1 }
        if !minimumAmountText.isEmpty { count += 1 }
        if !maximumAmountText.isEmpty { count += 1 }
        return count
    }

    /// Human-readable labels for active filter chips.
    public var activeLabels: [(id: String, label: String)] {
        var result: [(id: String, label: String)] = []
        if let cat = category {
            // Resolve canonical key (e.g. "system_food") to a display name
            let displayName = CategoryIcon.displayLabel(for: cat)
            result.append((id: "category", label: displayName))
        }
        if recurringOnly {
            result.append((id: "recurring", label: "Recurring"))
        }
        if !minimumAmountText.isEmpty {
            result.append((id: "min", label: "Min: \(minimumAmountText)"))
        }
        if !maximumAmountText.isEmpty {
            result.append((id: "max", label: "Max: \(maximumAmountText)"))
        }
        return result
    }

    public static let empty = AdvancedExpensesFilter()
}
