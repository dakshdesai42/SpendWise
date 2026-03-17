import SwiftUI
import WidgetKit

struct SpendWiseWidgetEntryView: View {
    var entry: SpendWiseWidgetEntry

    @Environment(\.widgetFamily) var family

    var body: some View {
        switch family {
        case .systemSmall:
            smallWidget
        case .systemMedium:
            mediumWidget
        default:
            smallWidget
        }
    }

    // MARK: - Small Widget

    private var smallWidget: some View {
        VStack(alignment: .leading, spacing: 6) {
            header

            Text(formatCurrency(entry.totalSpent))
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.6)
                .lineLimit(1)

            Text("spent")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))

            Spacer(minLength: 0)

            if let limit = entry.budgetLimit, limit > 0 {
                budgetBar(spent: entry.budgetSpent ?? entry.totalSpent, limit: limit)
            }

            HStack(spacing: 4) {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color(red: 50/255, green: 215/255, blue: 75/255))
                Text(formatCurrency(entry.totalIncome))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 50/255, green: 215/255, blue: 75/255))
                Spacer()
                Text("\(entry.transactionCount) txns")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(14)
    }

    // MARK: - Medium Widget

    private var mediumWidget: some View {
        HStack(spacing: 16) {
            // Left: summary
            VStack(alignment: .leading, spacing: 6) {
                header

                Text(formatCurrency(entry.totalSpent))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)

                Text("spent this month")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))

                Spacer(minLength: 0)

                if let limit = entry.budgetLimit, limit > 0 {
                    budgetBar(spent: entry.budgetSpent ?? entry.totalSpent, limit: limit)
                }

                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color(red: 50/255, green: 215/255, blue: 75/255))
                    Text(formatCurrency(entry.totalIncome))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(red: 50/255, green: 215/255, blue: 75/255))
                    Spacer()
                    Text("\(entry.transactionCount) txns")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Right: top categories
            if !entry.topCategories.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("TOP CATEGORIES")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.4))
                        .tracking(0.5)

                    ForEach(entry.topCategories.prefix(3), id: \.name) { cat in
                        categoryRow(name: cat.name, amount: cat.amount)
                    }

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
    }

    // MARK: - Components

    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: "dollarsign.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(red: 10/255, green: 132/255, blue: 255/255))
            Text(currentMonthName.uppercased())
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.6))
                .tracking(1)
        }
    }

    private func budgetBar(spent: Decimal, limit: Decimal) -> some View {
        let progress = min(1.0, NSDecimalNumber(decimal: spent / limit).doubleValue)
        let barColor = budgetColor(progress: progress)

        return VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.white.opacity(0.08))
                        .frame(height: 4)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(barColor)
                        .frame(width: geo.size.width * CGFloat(progress), height: 4)
                }
            }
            .frame(height: 4)

            Text("\(Int(progress * 100))% of budget")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(barColor.opacity(0.8))
        }
    }

    private func categoryRow(name: String, amount: Decimal) -> some View {
        let info = categoryInfo(for: name)
        let maxAmount = entry.topCategories.first?.amount ?? 1
        let ratio = maxAmount > 0 ? NSDecimalNumber(decimal: amount / maxAmount).doubleValue : 0

        return HStack(spacing: 8) {
            Image(systemName: info.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(info.color)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(info.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)

                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(info.color.opacity(0.5))
                        .frame(width: geo.size.width * CGFloat(ratio), height: 3)
                }
                .frame(height: 3)
            }

            Text(formatCurrency(amount))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
        }
    }

    // MARK: - Helpers

    private var currentMonthName: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM"
        return formatter.string(from: Date())
    }

    private func formatCurrency(_ amount: Decimal) -> String {
        let number = NSDecimalNumber(decimal: amount)
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = entry.currencyCode
        formatter.maximumFractionDigits = 0
        return formatter.string(from: number) ?? "$0"
    }

    private func budgetColor(progress: Double) -> Color {
        if progress < 0.7 { return Color(red: 50/255, green: 215/255, blue: 75/255) }
        if progress < 0.9 { return Color(red: 255/255, green: 159/255, blue: 10/255) }
        return Color(red: 255/255, green: 69/255, blue: 58/255)
    }

    private struct CategoryInfo {
        let symbol: String
        let color: Color
        let label: String
    }

    private func categoryInfo(for category: String) -> CategoryInfo {
        switch category.lowercased() {
        case "food", "dining", "restaurant", "groceries":
            return CategoryInfo(symbol: "fork.knife", color: Color(red: 10/255, green: 132/255, blue: 255/255), label: "Food")
        case "transport", "transportation", "travel":
            return CategoryInfo(symbol: "car.fill", color: Color(red: 191/255, green: 90/255, blue: 242/255), label: "Transport")
        case "rent", "housing", "mortgage":
            return CategoryInfo(symbol: "house.fill", color: Color(red: 50/255, green: 215/255, blue: 75/255), label: "Rent")
        case "entertainment", "fun", "movies", "games":
            return CategoryInfo(symbol: "film.fill", color: Color(red: 255/255, green: 159/255, blue: 10/255), label: "Entertainment")
        case "education", "school", "books":
            return CategoryInfo(symbol: "book.fill", color: Color(red: 100/255, green: 210/255, blue: 255/255), label: "Education")
        case "shopping", "clothes", "clothing":
            return CategoryInfo(symbol: "bag.fill", color: Color(red: 255/255, green: 55/255, blue: 95/255), label: "Shopping")
        case "health", "medical", "gym", "fitness":
            return CategoryInfo(symbol: "heart.fill", color: Color(red: 255/255, green: 69/255, blue: 58/255), label: "Health")
        case "subscription", "subscriptions":
            return CategoryInfo(symbol: "repeat", color: Color(red: 191/255, green: 90/255, blue: 242/255), label: "Subscription")
        default:
            return CategoryInfo(symbol: "ellipsis.circle.fill", color: .gray, label: category.capitalized)
        }
    }
}

// MARK: - Previews

#Preview("Small", as: .systemSmall) {
    SpendWiseMonthlyWidget()
} timeline: {
    SpendWiseWidgetEntry.placeholder
}

#Preview("Medium", as: .systemMedium) {
    SpendWiseMonthlyWidget()
} timeline: {
    SpendWiseWidgetEntry.placeholder
}
