#if canImport(SwiftUI)
import SwiftUI

public struct SpendingHeatmapView: View {
    @Bindable private var viewModel: SpendingHeatmapViewModel
    private let userId: String
    private let currencyCode: String

    @State private var showDaySheet = false

    private static let weekdaySymbols = ["S", "M", "T", "W", "T", "F", "S"]

    public init(
        viewModel: SpendingHeatmapViewModel,
        userId: String,
        currencyCode: String = "USD"
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: SpendWiseSpacing.xxl) {
                monthNavigator
                if viewModel.isLoading && viewModel.heatmapData == nil {
                    loadingState
                } else if let data = viewModel.heatmapData {
                    summaryHero(data)
                    unconvertedNotice(data.unconvertedTotalsByCurrency)
                    calendarGrid(data)
                    legendRow
                } else if let error = viewModel.errorMessage {
                    errorState(error)
                }
            }
            .padding(SpendWiseSpacing.xl)
        }
        .spendWiseScreenBackground()
        .navigationTitle("Spending Heatmap")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
        #endif
        .task { await viewModel.load(userId: userId, homeCurrency: currencyCode) }
        .sheet(isPresented: $showDaySheet) {
            if let day = viewModel.selectedDay {
                SpendingHeatmapDaySheet(
                    day: day,
                    currencyCode: currencyCode
                )
            }
        }
        .onChange(of: viewModel.selectedDay) { _, newValue in
            showDaySheet = newValue != nil
        }
        .onChange(of: showDaySheet) { _, isPresented in
            if !isPresented { viewModel.selectDay(nil) }
        }
    }

    // MARK: - Month Navigator

    // Shared `MonthNavigator` component — keeps month controls identical
    // across Dashboard / Activity / Budget / Heatmap.
    private var monthNavigator: some View {
        MonthNavigator(
            monthKey: viewModel.month,
            isAtCurrentMonth: !viewModel.canMoveToNextMonth,
            onPrevious: {
                Task {
                    viewModel.moveToPreviousMonth()
                    await viewModel.load(userId: userId, homeCurrency: currencyCode)
                }
            },
            onNext: {
                Task {
                    viewModel.moveToNextMonth()
                    await viewModel.load(userId: userId, homeCurrency: currencyCode)
                }
            },
            onSelectMonth: { month in
                Task {
                    // Single-step VM API — walk to the target, then load once.
                    var steps = 0
                    while viewModel.month != month, steps < 240 {
                        if month < viewModel.month {
                            viewModel.moveToPreviousMonth()
                        } else {
                            viewModel.moveToNextMonth()
                        }
                        steps += 1
                    }
                    await viewModel.load(userId: userId, homeCurrency: currencyCode)
                }
            }
        )
    }

    // MARK: - Summary Hero

    private func summaryHero(_ data: MonthHeatmapData) -> some View {
        SummaryBand(
            primary: .init(
                label: "Spent this month",
                value: CurrencyFormatter.format(data.monthTotal, currencyCode: currencyCode)
            ),
            secondary: [
                .init(
                    label: "Daily avg",
                    value: CurrencyFormatter.format(data.dailyAverage, currencyCode: currencyCode)
                ),
                .init(
                    label: "Active days",
                    value: "\(data.activeDayCount)",
                    tint: SpendWiseColors.accentGreen
                )
            ]
        )
    }

    @ViewBuilder
    private func unconvertedNotice(_ totals: [String: Decimal]) -> some View {
        if !totals.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(totals.keys.sorted(), id: \.self) { code in
                    Text("Plus \(CurrencyFormatter.format(totals[code] ?? .zero, currencyCode: code)) not converted")
                }
            }
            .font(SpendWiseFont.caption)
            .foregroundStyle(SpendWiseColors.accentOrange)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Calendar Grid

    private func calendarGrid(_ data: MonthHeatmapData) -> some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(spacing: SpendWiseSpacing.sm) {
                // Weekday header
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        Text(Self.weekdaySymbols[i])
                            .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.textTertiary)
                            .frame(maxWidth: .infinity)
                    }
                }

                // Day cells — keyed by cell.stableID so tap handlers map to the
                // correct day even after month navigation or refresh shifts indices.
                let weeks = calendarWeeks(for: data)
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 0) {
                        ForEach(week, id: \.stableID) { cell in
                            dayCellView(cell: cell)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    private func dayCellView(cell: CalendarCell) -> some View {
        Group {
            if let day = cell.day {
                Button {
                    if !day.expenses.isEmpty {
                        viewModel.selectDay(day)
                    }
                } label: {
                    VStack(spacing: 2) {
                        Text("\(cell.dayNumber)")
                            .font(SpendWiseFont.scaled(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(day.total > 0 ? SpendWiseColors.textPrimary : SpendWiseColors.textTertiary)

                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(intensityColor(day.intensity))
                            .frame(width: 28, height: 28)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.05), lineWidth: 0.5)
                            )
                    }
                }
                .buttonStyle(.spendWiseTappable)
            } else {
                Color.clear
                    .frame(height: 44)
            }
        }
    }

    // MARK: - Legend

    private var legendRow: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            Text("Less")
                .font(SpendWiseFont.scaled(size: 10, weight: .medium))
                .foregroundStyle(SpendWiseColors.textTertiary)
            ForEach(SpendingIntensity.allCases, id: \.rawValue) { intensity in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(intensityColor(intensity))
                    .frame(width: 16, height: 16)
            }
            Text("More")
                .font(SpendWiseFont.scaled(size: 10, weight: .medium))
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
    }

    // MARK: - Loading / Error

    private var loadingState: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            HStack(spacing: SpendWiseSpacing.md) {
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonView.StatCard()
                }
            }
            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: SpendWiseSpacing.sm) {
                    ForEach(0..<6, id: \.self) { _ in
                        SkeletonView.Bar(height: 30)
                    }
                }
            }
        }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(SpendWiseFont.scaled(size: 32))
                .foregroundStyle(SpendWiseColors.accentOrange)
            Text(message)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, SpendWiseSpacing.xxxl)
    }

    // MARK: - Helpers

    private struct CalendarCell: Identifiable {
        let id = UUID()
        let dayNumber: Int
        let day: DaySpending?
        let positionKey: String

        /// Stable identifier for ForEach — uses the day's own key when present,
        /// and falls back to a position-based key for leading/trailing empty
        /// cells. Prevents SwiftUI from mis-routing taps when the grid
        /// reshuffles on month change.
        var stableID: String {
            if let day { return "d:\(day.dayKey)" }
            return "empty:\(positionKey)"
        }
    }

    private func calendarWeeks(for data: MonthHeatmapData) -> [[CalendarCell]] {
        guard let monthStart = MonthKeyNavigator.date(from: data.month),
              let dayRange = Calendar.current.range(of: .day, in: .month, for: monthStart) else {
            return []
        }

        let firstWeekday = Calendar.current.component(.weekday, from: monthStart) - 1
        var cells: [CalendarCell] = []

        // Leading empty cells — positionKey scoped to the month so keys stay
        // stable within a view but differ across months.
        for i in 0..<firstWeekday {
            cells.append(CalendarCell(
                dayNumber: 0,
                day: nil,
                positionKey: "\(data.month)-lead-\(i)"
            ))
        }

        // Day cells
        for dayNum in 1...dayRange.count {
            guard let date = Calendar.current.date(byAdding: .day, value: dayNum - 1, to: monthStart) else {
                cells.append(CalendarCell(
                    dayNumber: dayNum,
                    day: nil,
                    positionKey: "\(data.month)-skip-\(dayNum)"
                ))
                continue
            }
            let key = DayKeyFormatter.dayKey(for: date)
            let daySpending = data.days[key]
            cells.append(CalendarCell(
                dayNumber: dayNum,
                day: daySpending,
                positionKey: "\(data.month)-d\(dayNum)"
            ))
        }

        // Pad to complete final week
        var trailingIndex = 0
        while cells.count % 7 != 0 {
            cells.append(CalendarCell(
                dayNumber: 0,
                day: nil,
                positionKey: "\(data.month)-trail-\(trailingIndex)"
            ))
            trailingIndex += 1
        }

        // Chunk into weeks
        return stride(from: 0, to: cells.count, by: 7).map {
            Array(cells[$0..<min($0 + 7, cells.count)])
        }
    }

    private func intensityColor(_ intensity: SpendingIntensity) -> Color {
        switch intensity {
        case .none:     return SpendWiseColors.surface
        case .low:      return SpendWiseColors.accentGreen.opacity(0.3)
        case .moderate: return SpendWiseColors.accentGreen.opacity(0.55)
        case .high:     return SpendWiseColors.accentOrange.opacity(0.6)
        case .veryHigh: return SpendWiseColors.accentRed.opacity(0.7)
        }
    }
}

// MARK: - CaseIterable for legend

extension SpendingIntensity: CaseIterable {
    public static var allCases: [SpendingIntensity] {
        [.none, .low, .moderate, .high, .veryHigh]
    }
}
#endif
