#if canImport(SwiftUI) && canImport(Charts)
import SwiftUI
import Charts

private enum TrendTab: String, CaseIterable {
    case spending = "Spending"
    case income = "Income"
}

public struct MonthlyTrendChart: View {
    private let trends: [MonthlyTrendPoint]
    private let currencyCode: String
    @State private var selectedTab: TrendTab = .spending
    @State private var selectedMonth: String?
    @State private var tabMotionDirection = 1

    public init(trends: [MonthlyTrendPoint], currencyCode: String = "USD") {
        self.trends = trends
        self.currencyCode = currencyCode
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
            tabPicker
            chartContent
        }
    }

    // MARK: - Tab Picker

    private var tabPicker: some View {
        SegmentedControl(
            selection: trendTabSelection,
            segments: TrendTab.allCases.map { .init(id: $0, label: $0.rawValue) }
        )
    }

    private var trendTabSelection: Binding<TrendTab> {
        Binding(
            get: { selectedTab },
            set: { selectTrendTab($0) }
        )
    }

    private func selectTrendTab(_ tab: TrendTab) {
        guard tab != selectedTab else { return }
        tabMotionDirection = tab == .income ? 1 : -1
        withAnimation(SpendWiseAnimation.spring) {
            selectedTab = tab
            selectedMonth = nil
        }
    }

    // MARK: - Chart Content

    @ViewBuilder
    private var chartContent: some View {
        Group {
            switch selectedTab {
            case .spending:
                trendChart(
                    valueFor: { $0.spending },
                    color: SpendWiseColors.accentBlue,
                    total: trends.reduce(Decimal.zero) { $0 + $1.spending },
                    label: "Total Spent",
                    comparisonFor: { $0.income },
                    comparisonColor: SpendWiseColors.accentGreen
                )
            case .income:
                trendChart(
                    valueFor: { $0.income },
                    color: SpendWiseColors.accentGreen,
                    total: trends.reduce(Decimal.zero) { $0 + $1.income },
                    label: "Total Earned",
                    comparisonFor: { $0.spending },
                    comparisonColor: SpendWiseColors.accentBlue
                )
            }
        }
        .id(selectedTab)
        .transition(tabContentTransition)
        .animation(SpendWiseAnimation.spring, value: selectedTab)
    }

    private var tabContentTransition: AnyTransition {
        let insertion: Edge = tabMotionDirection >= 0 ? .trailing : .leading
        let removal: Edge = tabMotionDirection >= 0 ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertion).combined(with: .opacity),
            removal: .move(edge: removal).combined(with: .opacity)
        )
    }

    private var currentMonthKey: String {
        MonthKeyFormatter.monthKey(for: Date())
    }

    private func trendChart(
        valueFor: @escaping (MonthlyTrendPoint) -> Decimal,
        color: Color,
        total: Decimal,
        label: String,
        comparisonFor: @escaping (MonthlyTrendPoint) -> Decimal,
        comparisonColor: Color
    ) -> some View {
        let selectedPoint = trends.first { $0.month == selectedMonth }
        let displayAmount = selectedPoint.map(valueFor) ?? total
        let displayLabel = selectedPoint?.label ?? label

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: SpendWiseSpacing.sm) {
                Text(CurrencyFormatter.format(displayAmount, currencyCode: currencyCode))
                    .font(SpendWiseFont.title2)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())
                Text(displayLabel)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .animation(SpendWiseAnimation.snappy, value: selectedMonth)

            Chart(trends) { point in
                let value = NSDecimalNumber(decimal: valueFor(point)).doubleValue
                let compValue = NSDecimalNumber(decimal: comparisonFor(point)).doubleValue

                // Current month subtle background highlight
                if point.month == currentMonthKey {
                    RectangleMark(
                        x: .value("Month", point.label),
                        yStart: .value("Start", 0),
                        yEnd: .value("End", value * 1.15)
                    )
                    .foregroundStyle(color.opacity(0.06))
                }

                // Faint comparison line
                if compValue > 0 {
                    LineMark(
                        x: .value("Month", point.label),
                        y: .value("Comparison", compValue),
                        series: .value("Series", "comparison")
                    )
                    .foregroundStyle(comparisonColor.opacity(0.2))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    .interpolationMethod(.monotone)
                }

                AreaMark(
                    x: .value("Month", point.label),
                    y: .value("Amount", value)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [color.opacity(0.4), color.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.monotone)

                LineMark(
                    x: .value("Month", point.label),
                    y: .value("Amount", value),
                    series: .value("Series", "primary")
                )
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .interpolationMethod(.monotone)

                if selectedMonth == point.month {
                    PointMark(
                        x: .value("Month", point.label),
                        y: .value("Amount", value)
                    )
                    .foregroundStyle(.white)
                    .symbolSize(60)

                    PointMark(
                        x: .value("Month", point.label),
                        y: .value("Amount", value)
                    )
                    .foregroundStyle(color)
                    .symbolSize(30)

                    RuleMark(x: .value("Month", point.label))
                        .foregroundStyle(color.opacity(0.3))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                } else if selectedMonth == nil && point == trends.last {
                    PointMark(
                        x: .value("Month", point.label),
                        y: .value("Amount", value)
                    )
                    .foregroundStyle(color)
                    .symbolSize(40)
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic) { _ in
                    AxisValueLabel()
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .font(SpendWiseFont.caption)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                        .foregroundStyle(SpendWiseColors.separator)
                    AxisValueLabel {
                        if let doubleVal = value.as(Double.self) {
                            Text(shortCurrency(doubleVal))
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                    }
                }
            }
            .chartYScale(domain: .automatic(includesZero: true))
            .chartPlotStyle { plot in
                plot.frame(height: 160)
            }
            .chartXSelection(value: $selectedMonth)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { drag in
                                    let origin = geometry[proxy.plotFrame!].origin
                                    let x = drag.location.x - origin.x
                                    if let label: String = proxy.value(atX: x) {
                                        if let match = trends.first(where: { $0.label == label }) {
                                            if selectedMonth != match.month {
                                                selectedMonth = match.month
                                                HapticFeedback.light()
                                            }
                                        }
                                    }
                                }
                                .onEnded { _ in
                                    selectedMonth = nil
                                }
                        )
                }
            }
        }
    }

    // MARK: - Helpers

    private func shortCurrency(_ value: Double) -> String {
        let symbol = CurrencyFormatter.symbol(for: currencyCode)
        if value >= 1_000_000 {
            return "\(symbol)\(String(format: "%.0f", value / 1_000_000))M"
        } else if value >= 1_000 {
            return "\(symbol)\(String(format: "%.0f", value / 1_000))K"
        } else if value > 0 {
            return "\(symbol)\(String(format: "%.0f", value))"
        }
        return "\(symbol)0"
    }
}
#endif
