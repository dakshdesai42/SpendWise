import SwiftUI
import WidgetKit
import AppIntents

// MARK: - Widget palette
//
// Mirrors the app's Midnight theme (values sampled from the design system)
// so the widget reads as a window into SpendWise, not a generic dark tile.
enum WidgetPalette {
    static let blue = Color(red: 0x3F / 255, green: 0x83 / 255, blue: 0xF8 / 255)
    static let green = Color(red: 0x43 / 255, green: 0xD1 / 255, blue: 0x8C / 255)
    static let amber = Color(red: 0xF6 / 255, green: 0xB4 / 255, blue: 0x4B / 255)
    static let red = Color(red: 0xFF / 255, green: 0x5C / 255, blue: 0x7A / 255)

    /// The app's night canvas: navy falling to near-black, lit by a soft
    /// blue glow from the top - the same atmosphere as every screen.
    static var background: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0x0A / 255, green: 0x13 / 255, blue: 0x22 / 255),
                    Color(red: 0x07 / 255, green: 0x0B / 255, blue: 0x14 / 255),
                    Color(red: 0x05 / 255, green: 0x08 / 255, blue: 0x0D / 255)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [blue.opacity(0.12), Color.clear],
                center: .top,
                startRadius: 4,
                endRadius: 220
            )
            .blendMode(.screen)
        }
    }
}

struct SpendWiseWidgetEntryView: View {
    var entry: SpendWiseWidgetEntry

    @Environment(\.widgetFamily) var family

    var body: some View {
        switch family {
        case .systemSmall:
            smallWidget
                .widgetURL(URL(string: "spendwise://add"))
        case .systemMedium:
            mediumWidget
        case .systemLarge:
            largeWidget
        case .accessoryCircular:
            accessoryCircular
        case .accessoryRectangular:
            accessoryRectangular
        case .accessoryInline:
            accessoryInline
        default:
            smallWidget
        }
    }

    /// One line above the clock: the single most useful number right now.
    private var accessoryInline: some View {
        Group {
            if let safe = entry.safeToSpendToday {
                Text("\(formatCurrency(safe)) safe today")
            } else if let today = entry.spentToday, today > 0 {
                Text("\(formatCurrency(today)) spent today")
            } else {
                Text("\(formatCurrency(entry.totalSpent)) this month")
            }
        }
        .widgetURL(URL(string: "spendwise://add"))
    }

    // MARK: - Lock Screen Accessories

    private var accessoryCircular: some View {
        Gauge(value: budgetProgressValue) {
            Text("SW")
        } currentValueLabel: {
            Text(compactCurrency(entry.budgetLimit.map { max(0, $0 - (entry.budgetSpent ?? entry.totalSpent)) } ?? entry.totalSpent))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.6)
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetURL(URL(string: "spendwise://add"))
    }

    private var accessoryRectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "dollarsign.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text("SpendWise")
                    .font(.system(size: 12, weight: .semibold))
            }
            Text("\(formatCurrency(entry.totalSpent)) spent")
                .font(.system(size: 14, weight: .bold, design: .rounded))
            if let safe = entry.safeToSpendToday, let today = entry.spentToday, today > 0 {
                Text("\(formatCurrency(today)) today · \(formatCurrency(safe)) safe")
                    .font(.system(size: 12, weight: .medium))
            } else if let safe = entry.safeToSpendToday {
                Text("\(formatCurrency(safe)) safe today")
                    .font(.system(size: 12, weight: .medium))
            } else if let today = entry.spentToday, today > 0 {
                Text("\(formatCurrency(today)) spent today")
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .widgetURL(URL(string: "spendwise://add"))
    }

    private var budgetProgressValue: Double {
        guard let limit = entry.budgetLimit, limit > 0 else { return 0 }
        return min(1.0, NSDecimalNumber(decimal: (entry.budgetSpent ?? entry.totalSpent) / limit).doubleValue)
    }

    private func compactCurrency(_ amount: Decimal) -> String {
        let value = NSDecimalNumber(decimal: amount).doubleValue
        if value >= 1000 { return String(format: "%.1fk", value / 1000) }
        return String(format: "%.0f", value)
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

            deltaCaption

            Spacer(minLength: 0)

            if let limit = entry.budgetLimit, limit > 0 {
                budgetBar(spent: entry.budgetSpent ?? entry.totalSpent, limit: limit)
            }

            if let safe = entry.safeToSpendToday {
                safeTodayRow(safe)
            } else {
                incomeTransactionRow
            }
        }
        .padding(14)
    }

    // MARK: - Medium Widget

    private var mediumWidget: some View {
        HStack(spacing: 16) {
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

                if let safe = entry.safeToSpendToday {
                    safeTodayRow(safe)
                } else {
                    incomeTransactionRow
                }

                quickAddRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 10) {
                if let bill = entry.upcomingBills.first {
                    label("NEXT BILL")
                    billRow(bill)
                }

                if !entry.topCategories.isEmpty {
                    label("TOP CATEGORIES")
                    ForEach(entry.topCategories.prefix(entry.upcomingBills.isEmpty ? 3 : 2)) { category in
                        categoryRow(entry: category)
                    }
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
    }

    // MARK: - Large Widget

    private var largeWidget: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    header
                    Text(formatCurrency(entry.totalSpent))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    deltaCaption
                }
                Spacer()
                if let safe = entry.safeToSpendToday {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(formatCurrency(safe))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(WidgetPalette.green)
                        Text("safe today")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                        if let today = entry.spentToday, today > 0 {
                            Text("\(formatCurrency(today)) spent today")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                    }
                }
            }

            if let limit = entry.budgetLimit, limit > 0 {
                budgetBar(spent: entry.budgetSpent ?? entry.totalSpent, limit: limit)
            }

            weekBarsRow

            if !entry.upcomingBills.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    label("UPCOMING")
                    ForEach(entry.upcomingBills.prefix(2)) { bill in
                        billRow(bill)
                    }
                }
            }

            if !entry.topCategories.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    label("TOP CATEGORIES")
                    ForEach(entry.topCategories.prefix(3)) { category in
                        categoryRow(entry: category)
                    }
                }
            }

            Spacer(minLength: 0)
            quickAddRow
        }
        .padding(14)
    }

    // MARK: - Components

    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: "dollarsign.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(WidgetPalette.blue)
            Text(currentMonthName.uppercased())
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.6))
                .tracking(1)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white.opacity(0.4))
            .tracking(0.5)
    }

    private var incomeTransactionRow: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.up.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(WidgetPalette.green)
            Text(formatCurrency(entry.totalIncome))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(WidgetPalette.green)
            Spacer()
            Text("\(entry.transactionCount) txns")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.4))
        }
    }

    @ViewBuilder
    private var deltaCaption: some View {
        if let delta = entry.momPercentChange, abs(delta) >= 3 {
            HStack(spacing: 3) {
                Image(systemName: delta < 0 ? "arrow.down.right" : "arrow.up.right")
                    .font(.system(size: 9, weight: .bold))
                Text("\(abs(Int(delta.rounded())))% vs last month")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(delta < 0
                ? WidgetPalette.green
                : WidgetPalette.amber)
        } else {
            Text("spent this month")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
    }

    @ViewBuilder
    private var quickAddRow: some View {
        HStack(spacing: 6) {
            ForEach(entry.quickAdds.prefix(2)) { item in
                Button(intent: WidgetQuickLogIntent(merchant: item.merchant, amount: item.amount, category: item.category)) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 9, weight: .bold))
                        Text("\(item.merchant) \(compactCurrency(item.amount))")
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if entry.pendingQueuedCount > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text("\(entry.pendingQueuedCount) queued")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(WidgetPalette.green)
            }

            Spacer(minLength: 0)

            if let url = URL(string: "spendwise://add") {
                Link(destination: url) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(WidgetPalette.blue, in: Circle())
                }
            }
        }
    }

    @ViewBuilder
    private var weekBarsRow: some View {
        if !entry.weekBars.isEmpty {
            let maxValue = entry.weekBars.max() ?? 1
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(entry.weekBars.enumerated()), id: \.offset) { index, value in
                    let ratio = maxValue > 0
                        ? CGFloat(NSDecimalNumber(decimal: value / maxValue).doubleValue)
                        : 0
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(index == entry.weekBars.count - 1
                              ? WidgetPalette.blue
                              : WidgetPalette.blue.opacity(0.4))
                        .frame(height: max(3, ratio * 26))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 28, alignment: .bottom)
        }
    }

    private func safeTodayRow(_ amount: Decimal) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(WidgetPalette.green)
            Text("\(formatCurrency(amount)) safe today")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(WidgetPalette.green)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
    }

    private func billRow(_ bill: WidgetBill) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bill.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                Text("\(formatCurrency(bill.amount, currencyCode: bill.currency)) · \(dueLabel(bill.dueDate))")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isDueSoon(bill.dueDate) ? WidgetPalette.amber : .white.opacity(0.5))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(intent: MarkBillPaidIntent(ruleId: bill.ruleId, dueDateEpoch: bill.dueDateEpoch)) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(WidgetPalette.green)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mark \(bill.name) as paid")
        }
        .padding(8)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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

    private func categoryRow(entry category: WidgetCategoryItem) -> some View {
        let fallback = categoryInfo(for: category.name)
        let label = category.displayName ?? fallback.label
        let symbol = category.icon ?? fallback.symbol
        let color = category.colorHex.map(Self.color(fromHex:)) ?? fallback.color
        let maxAmount = entry.topCategories.first?.amount ?? 1
        let ratio = maxAmount > 0 ? NSDecimalNumber(decimal: category.amount / maxAmount).doubleValue : 0

        return HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)

                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(color.opacity(0.5))
                        .frame(width: geo.size.width * CGFloat(ratio), height: 3)
                }
                .frame(height: 3)
            }

            Text(formatCurrency(category.amount))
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

    private func formatCurrency(_ amount: Decimal, currencyCode: String? = nil) -> String {
        let number = NSDecimalNumber(decimal: amount)
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode ?? entry.currencyCode
        formatter.maximumFractionDigits = 0
        return formatter.string(from: number) ?? "$0"
    }

    private func dueLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "today" }
        if Calendar.current.isDateInTomorrow(date) { return "tomorrow" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }

    private func isDueSoon(_ date: Date) -> Bool {
        (Calendar.current.dateComponents([.day], from: Date(), to: date).day ?? 99) < 3
    }

    private func budgetColor(progress: Double) -> Color {
        if progress < 0.7 { return WidgetPalette.green }
        if progress < 0.9 { return WidgetPalette.amber }
        return WidgetPalette.red
    }

    private struct CategoryInfo {
        let symbol: String
        let color: Color
        let label: String
    }

    private func categoryInfo(for category: String) -> CategoryInfo {
        let key = category.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        switch key {
        case "food", "dining", "restaurant", "groceries", "system_food":
            return CategoryInfo(symbol: "fork.knife", color: WidgetPalette.blue, label: "Food")
        case "transport", "transportation", "travel", "system_transport":
            return CategoryInfo(symbol: "car.fill", color: Color(red: 191/255, green: 90/255, blue: 242/255), label: "Transport")
        case "rent", "housing", "mortgage", "system_rent":
            return CategoryInfo(symbol: "house.fill", color: WidgetPalette.green, label: "Rent")
        case "entertainment", "fun", "movies", "games", "system_entertainment":
            return CategoryInfo(symbol: "film.fill", color: WidgetPalette.amber, label: "Entertainment")
        case "education", "school", "books", "system_education":
            return CategoryInfo(symbol: "book.fill", color: Color(red: 100/255, green: 210/255, blue: 255/255), label: "Education")
        case "shopping", "clothes", "clothing", "system_shopping":
            return CategoryInfo(symbol: "bag.fill", color: Color(red: 255/255, green: 55/255, blue: 95/255), label: "Shopping")
        case "health", "medical", "gym", "fitness", "system_health":
            return CategoryInfo(symbol: "heart.fill", color: WidgetPalette.red, label: "Health")
        case "subscription", "subscriptions", "system_subscription":
            return CategoryInfo(symbol: "repeat", color: Color(red: 191/255, green: 90/255, blue: 242/255), label: "Subscription")
        case "utilities", "bills", "system_utilities":
            return CategoryInfo(symbol: "bolt.fill", color: WidgetPalette.amber, label: "Utilities")
        case "system_other_expense":
            return CategoryInfo(symbol: "ellipsis.circle.fill", color: .gray, label: "Other")
        default:
            return CategoryInfo(symbol: "ellipsis.circle.fill", color: .gray, label: category.capitalized)
        }
    }

    nonisolated private static func color(fromHex hex: String) -> Color {
        var h = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let rgb = UInt64(h, radix: 16) else { return .gray }
        return Color(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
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

#Preview("Large", as: .systemLarge) {
    SpendWiseMonthlyWidget()
} timeline: {
    SpendWiseWidgetEntry.placeholder
}
