#if canImport(SwiftUI)
import SwiftUI

public enum CategoryIcon {
    public struct Info {
        public let symbol: String
        public let color: Color
        public let label: String
    }

    public static func info(for category: String) -> Info {
        switch category.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "food", "dining", "restaurant", "groceries":
            return Info(symbol: "fork.knife", color: SpendWiseColors.accentBlue, label: "Food")
        case "transport", "transportation", "travel", "uber", "lyft":
            return Info(symbol: "car.fill", color: SpendWiseColors.accentPurple, label: "Transport")
        case "rent", "housing", "mortgage":
            return Info(symbol: "house.fill", color: SpendWiseColors.accentGreen, label: "Rent")
        case "entertainment", "fun", "movies", "games":
            return Info(symbol: "film.fill", color: SpendWiseColors.accentOrange, label: "Entertainment")
        case "education", "school", "books", "courses":
            return Info(symbol: "book.fill", color: SpendWiseColors.accentCyan, label: "Education")
        case "shopping", "clothes", "clothing", "retail":
            return Info(symbol: "bag.fill", color: SpendWiseColors.accentPink, label: "Shopping")
        case "health", "medical", "pharmacy", "gym", "fitness":
            return Info(symbol: "heart.fill", color: SpendWiseColors.accentRed, label: "Health")
        case "salary", "income", "paycheck", "wages":
            return Info(symbol: "banknote.fill", color: SpendWiseColors.accentGreen, label: "Salary")
        case "freelance", "contract", "side hustle":
            return Info(symbol: "laptopcomputer", color: SpendWiseColors.accentCyan, label: "Freelance")
        case "investment", "investments", "dividends", "stocks":
            return Info(symbol: "chart.line.uptrend.xyaxis", color: SpendWiseColors.accentBlue, label: "Investment")
        case "gift", "gifts", "bonus":
            return Info(symbol: "gift.fill", color: SpendWiseColors.accentPink, label: "Gift")
        case "refund", "reimbursement", "cashback":
            return Info(symbol: "arrow.uturn.backward.circle.fill", color: SpendWiseColors.accentOrange, label: "Refund")
        case "rental", "rental income", "property":
            return Info(symbol: "building.2.fill", color: SpendWiseColors.accentPurple, label: "Rental")
        case "subscription", "subscriptions":
            return Info(symbol: "repeat", color: SpendWiseColors.accentPurple, label: "Subscription")
        case "utilities", "bills":
            return Info(symbol: "bolt.fill", color: SpendWiseColors.accentOrange, label: "Utilities")
        default:
            return Info(symbol: "ellipsis.circle.fill", color: Color(white: 0.55), label: "Other")
        }
    }
}

public struct CategoryIconView: View {
    private let category: String
    private let size: CGFloat

    public init(category: String, size: CGFloat = 36) {
        self.category = category
        self.size = size
    }

    public var body: some View {
        let info = CategoryIcon.info(for: category)
        ZStack {
            Circle()
                .fill(info.color.opacity(0.15))
            Image(systemName: info.symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(info.color)
        }
        .frame(width: size, height: size)
    }
}
#endif
