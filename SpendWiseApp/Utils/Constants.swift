import SwiftUI

// MARK: - Category Model

struct ExpenseCategory: Identifiable, Equatable, Hashable {
    let id: String
    let label: String
    let icon: String
    let color: Color

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Currency Info

struct CurrencyInfo: Identifiable, Equatable {
    let code: String
    let name: String
    let symbol: String

    var id: String { code }
}

// MARK: - Achievement

struct Achievement: Identifiable, Equatable {
    let id: String
    let title: String
    let description: String
    let icon: String
}

// MARK: - Constants

enum Constants {

    // MARK: - Expense Categories

    static let expenseCategories: [ExpenseCategory] = [
        ExpenseCategory(id: "food", label: "Food & Dining", icon: "🍔", color: Color(hex: "#FF6B6B")),
        ExpenseCategory(id: "transport", label: "Transport", icon: "🚗", color: Color(hex: "#4ECDC4")),
        ExpenseCategory(id: "shopping", label: "Shopping", icon: "🛍️", color: Color(hex: "#45B7D1")),
        ExpenseCategory(id: "entertainment", label: "Entertainment", icon: "🎬", color: Color(hex: "#F7DC6F")),
        ExpenseCategory(id: "bills", label: "Bills & Utilities", icon: "📄", color: Color(hex: "#BB8FCE")),
        ExpenseCategory(id: "health", label: "Health", icon: "🏥", color: Color(hex: "#82E0AA")),
        ExpenseCategory(id: "education", label: "Education", icon: "📚", color: Color(hex: "#F0B27A")),
        ExpenseCategory(id: "other", label: "Other", icon: "📦", color: Color(hex: "#AEB6BF")),
    ]

    static let expenseCategoryMap: [String: ExpenseCategory] = Dictionary(
        uniqueKeysWithValues: expenseCategories.map { ($0.id, $0) }
    )

    // MARK: - Income Categories

    static let incomeCategories: [ExpenseCategory] = [
        ExpenseCategory(id: "salary", label: "Salary", icon: "💼", color: Color(hex: "#22c55e")),
        ExpenseCategory(id: "freelance", label: "Freelance", icon: "🧑‍💻", color: Color(hex: "#10b981")),
        ExpenseCategory(id: "business", label: "Business", icon: "🏢", color: Color(hex: "#14b8a6")),
        ExpenseCategory(id: "investment", label: "Investment", icon: "📈", color: Color(hex: "#06b6d4")),
        ExpenseCategory(id: "stipend", label: "Stipend", icon: "🎓", color: Color(hex: "#0ea5e9")),
        ExpenseCategory(id: "gift", label: "Gift", icon: "🎁", color: Color(hex: "#8b5cf6")),
        ExpenseCategory(id: "refund", label: "Refund", icon: "↩️", color: Color(hex: "#f59e0b")),
        ExpenseCategory(id: "other_income", label: "Other", icon: "💰", color: Color(hex: "#6b7280")),
    ]

    static let incomeCategoryMap: [String: ExpenseCategory] = Dictionary(
        uniqueKeysWithValues: incomeCategories.map { ($0.id, $0) }
    )

    // MARK: - All Categories Helper

    static func category(for id: String, type: TransactionType) -> ExpenseCategory {
        if type == .income {
            return incomeCategoryMap[id] ?? incomeCategories.last!
        }
        return expenseCategoryMap[id] ?? expenseCategories.last!
    }

    // MARK: - Currencies

    static let popularCurrencies: [CurrencyInfo] = [
        CurrencyInfo(code: "USD", name: "US Dollar", symbol: "$"),
        CurrencyInfo(code: "EUR", name: "Euro", symbol: "€"),
        CurrencyInfo(code: "GBP", name: "British Pound", symbol: "£"),
        CurrencyInfo(code: "INR", name: "Indian Rupee", symbol: "₹"),
        CurrencyInfo(code: "JPY", name: "Japanese Yen", symbol: "¥"),
        CurrencyInfo(code: "CNY", name: "Chinese Yuan", symbol: "¥"),
        CurrencyInfo(code: "CAD", name: "Canadian Dollar", symbol: "CA$"),
        CurrencyInfo(code: "AUD", name: "Australian Dollar", symbol: "A$"),
        CurrencyInfo(code: "CHF", name: "Swiss Franc", symbol: "CHF"),
        CurrencyInfo(code: "KRW", name: "South Korean Won", symbol: "₩"),
        CurrencyInfo(code: "SGD", name: "Singapore Dollar", symbol: "S$"),
        CurrencyInfo(code: "HKD", name: "Hong Kong Dollar", symbol: "HK$"),
        CurrencyInfo(code: "SEK", name: "Swedish Krona", symbol: "kr"),
        CurrencyInfo(code: "NOK", name: "Norwegian Krone", symbol: "kr"),
        CurrencyInfo(code: "DKK", name: "Danish Krone", symbol: "kr"),
        CurrencyInfo(code: "NZD", name: "New Zealand Dollar", symbol: "NZ$"),
        CurrencyInfo(code: "ZAR", name: "South African Rand", symbol: "R"),
        CurrencyInfo(code: "BRL", name: "Brazilian Real", symbol: "R$"),
        CurrencyInfo(code: "MXN", name: "Mexican Peso", symbol: "MX$"),
        CurrencyInfo(code: "AED", name: "UAE Dirham", symbol: "د.إ"),
        CurrencyInfo(code: "SAR", name: "Saudi Riyal", symbol: "﷼"),
        CurrencyInfo(code: "THB", name: "Thai Baht", symbol: "฿"),
        CurrencyInfo(code: "MYR", name: "Malaysian Ringgit", symbol: "RM"),
        CurrencyInfo(code: "IDR", name: "Indonesian Rupiah", symbol: "Rp"),
        CurrencyInfo(code: "PHP", name: "Philippine Peso", symbol: "₱"),
        CurrencyInfo(code: "TWD", name: "Taiwan Dollar", symbol: "NT$"),
        CurrencyInfo(code: "PLN", name: "Polish Zloty", symbol: "zł"),
        CurrencyInfo(code: "TRY", name: "Turkish Lira", symbol: "₺"),
        CurrencyInfo(code: "RUB", name: "Russian Ruble", symbol: "₽"),
        CurrencyInfo(code: "CZK", name: "Czech Koruna", symbol: "Kč"),
        CurrencyInfo(code: "HUF", name: "Hungarian Forint", symbol: "Ft"),
        CurrencyInfo(code: "ILS", name: "Israeli Shekel", symbol: "₪"),
        CurrencyInfo(code: "CLP", name: "Chilean Peso", symbol: "CL$"),
        CurrencyInfo(code: "ARS", name: "Argentine Peso", symbol: "AR$"),
        CurrencyInfo(code: "COP", name: "Colombian Peso", symbol: "CO$"),
    ]

    static let currencyMap: [String: CurrencyInfo] = Dictionary(
        uniqueKeysWithValues: popularCurrencies.map { ($0.code, $0) }
    )

    // MARK: - Achievements

    static let achievements: [Achievement] = [
        Achievement(id: "streak_3", title: "3-Day Streak", description: "Logged expenses 3 days in a row", icon: "🔥"),
        Achievement(id: "streak_7", title: "Week Warrior", description: "Logged expenses 7 days in a row", icon: "⚡"),
        Achievement(id: "streak_30", title: "Monthly Master", description: "Logged expenses 30 days in a row", icon: "🏆"),
        Achievement(id: "first_budget", title: "Budget Boss", description: "Set your first monthly budget", icon: "📊"),
        Achievement(id: "first_goal", title: "Goal Getter", description: "Created your first savings goal", icon: "🎯"),
        Achievement(id: "first_import", title: "Import Pro", description: "Imported your first bank statement", icon: "📥"),
        Achievement(id: "first_recurring", title: "Autopilot", description: "Set up your first recurring expense", icon: "🔁"),
        Achievement(id: "under_budget", title: "Under Budget", description: "Finished a month under budget", icon: "💚"),
    ]
}
