#if canImport(SwiftUI)
import SwiftUI

// MARK: - MonthNavigator
//
// THE month selector. One grammar everywhere a screen travels in time:
// small chevrons at the edges, a small-caps month label in the middle that
// opens the jump-to-month grid, an optional horizontal swipe, and the next
// chevron capped at the current month. Activity, Budget, Heatmap, and the
// Home hero all render this exact row — no dialects.

public struct MonthNavigator: View {
    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM"; return f
    }()
    private static let monthYearFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"; return f
    }()

    private let monthKey: String
    private let isAtCurrentMonth: Bool
    /// Optional words before the month ("Spent in" → "SPENT IN JUNE").
    private let titlePrefix: String?
    /// Screens whose hero already owns a month-swipe gesture pass false so
    /// one swipe never steps two months.
    private let swipeEnabled: Bool
    private let onPrevious: () -> Void
    private let onNext: () -> Void
    private let onSelectMonth: ((String) -> Void)?

    @State private var showMonthPicker = false

    public init(
        monthKey: String,
        isAtCurrentMonth: Bool,
        titlePrefix: String? = nil,
        swipeEnabled: Bool = true,
        onPrevious: @escaping () -> Void,
        onNext: @escaping () -> Void,
        onSelectMonth: ((String) -> Void)? = nil
    ) {
        self.monthKey = monthKey
        self.isAtCurrentMonth = isAtCurrentMonth
        self.titlePrefix = titlePrefix
        self.swipeEnabled = swipeEnabled
        self.onPrevious = onPrevious
        self.onNext = onNext
        self.onSelectMonth = onSelectMonth
    }

    public var body: some View {
        // ONE compact control: chevrons hug the label instead of drifting
        // to the screen edges — arrows and month read as a single object.
        HStack(spacing: SpendWiseSpacing.sm) {
            IconButton("chevron.left", size: .small) {
                HapticFeedback.selection()
                onPrevious()
            }
            .accessibilityLabel("Previous month")

            label

            IconButton("chevron.right", size: .small, isEnabled: !isAtCurrentMonth) {
                HapticFeedback.selection()
                onNext()
            }
            .accessibilityLabel("Next month")
            .accessibilityHint(isAtCurrentMonth ? "Already showing the current month" : "Shows next month")
        }
        .frame(maxWidth: .infinity)
        .animation(SpendWiseAnimation.quick, value: monthKey)
        .contentShape(Rectangle())
        // Swipe between months: right = back in time, left = forward.
        // `simultaneousGesture` (not `.gesture`) so the chevron and label
        // buttons inside respond on the FIRST tap.
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard swipeEnabled,
                          abs(value.translation.width) > abs(value.translation.height) else { return }
                    if value.translation.width > 0 {
                        HapticFeedback.selection()
                        onPrevious()
                    } else if !isAtCurrentMonth {
                        HapticFeedback.selection()
                        onNext()
                    }
                }
        )
        .sheet(isPresented: $showMonthPicker) {
            MonthYearPickerSheet(
                selectedMonthKey: monthKey,
                onSelect: { key in
                    showMonthPicker = false
                    guard key != monthKey else { return }
                    HapticFeedback.selection()
                    onSelectMonth?(key)
                }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.hidden)
        }
    }

    /// "JUNE" within the current year, "JUNE 2025" across years, with the
    /// optional prefix ("SPENT IN JUNE").
    private var displayLabel: String {
        guard let date = MonthKeyNavigator.date(from: monthKey) else { return monthKey }
        let sameYear = Calendar.current.component(.year, from: date)
            == Calendar.current.component(.year, from: Date())
        let month = sameYear
            ? Self.monthFormatter.string(from: date)
            : Self.monthYearFormatter.string(from: date)
        if let titlePrefix, !titlePrefix.isEmpty {
            return "\(titlePrefix) \(month)"
        }
        return month
    }

    @ViewBuilder
    private var label: some View {
        if onSelectMonth != nil {
            Button {
                HapticFeedback.light()
                showMonthPicker = true
            } label: {
                HStack(spacing: 5) {
                    Text(displayLabel.uppercased())
                        .font(SpendWiseFont.label)
                        .tracking(1.2)
                        .contentTransition(.opacity)
                    Image(systemName: "chevron.down")
                        .font(SpendWiseFont.scaled(size: 8, weight: .bold))
                }
                .foregroundStyle(SpendWiseColors.textTertiary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityLabel("Currently viewing \(displayLabel)")
            .accessibilityHint("Opens a month picker")
        } else {
            Text(displayLabel.uppercased())
                .font(SpendWiseFont.label)
                .tracking(1.2)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .contentTransition(.opacity)
                .accessibilityLabel("Currently viewing \(displayLabel)")
        }
    }
}

// MARK: - MonthYearPickerSheet
//
// Year stepper + 4×3 month grid. Future months are disabled — the app's
// month navigation is historical by design (matches the chevron cap).

struct MonthYearPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let selectedMonthKey: String
    let onSelect: (String) -> Void

    @State private var displayedYear: Int

    private let currentMonthKey = MonthKeyFormatter.monthKey(for: Date())

    init(selectedMonthKey: String, onSelect: @escaping (String) -> Void) {
        self.selectedMonthKey = selectedMonthKey
        self.onSelect = onSelect
        let year = Int(selectedMonthKey.prefix(4)) ?? Calendar.current.component(.year, from: Date())
        self._displayedYear = State(initialValue: year)
    }

    private var currentYear: Int {
        Int(currentMonthKey.prefix(4)) ?? Calendar.current.component(.year, from: Date())
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: SpendWiseSpacing.xl) {
                yearStepper
                monthGrid
                Spacer(minLength: 0)
            }
            .padding(SpendWiseSpacing.xl)
            .spendWiseScreenBackground()
            .navigationTitle("Jump to Month")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
        }
    }

    private var yearStepper: some View {
        HStack {
            IconButton("chevron.left", size: .small) {
                withAnimation(SpendWiseAnimation.quick) { displayedYear -= 1 }
            }
            .accessibilityLabel("Previous year")

            Spacer()

            Text(String(displayedYear))
                .font(SpendWiseFont.title2)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .contentTransition(.numericText())

            Spacer()

            IconButton("chevron.right", size: .small, isEnabled: displayedYear < currentYear) {
                withAnimation(SpendWiseAnimation.quick) { displayedYear += 1 }
            }
            .accessibilityLabel("Next year")
        }
    }

    private var monthGrid: some View {
        let symbols = Calendar.current.shortMonthSymbols

        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: SpendWiseSpacing.sm), count: 4),
            spacing: SpendWiseSpacing.sm
        ) {
            ForEach(1...12, id: \.self) { month in
                let key = String(format: "%04d-%02d", displayedYear, month)
                let isFuture = key > currentMonthKey
                let isSelected = key == selectedMonthKey

                Button {
                    onSelect(key)
                } label: {
                    Text(symbols[month - 1])
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(
                            isFuture
                                ? SpendWiseColors.textTertiary.opacity(0.4)
                                : (isSelected ? SpendWiseColors.accentBlue : SpendWiseColors.textPrimary)
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, SpendWiseSpacing.md)
                        .background(isSelected ? SpendWiseColors.accentBlue.opacity(0.15) : SpendWiseColors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                                .strokeBorder(
                                    isSelected ? SpendWiseColors.accentBlue.opacity(0.4) : SpendWiseColors.surfaceBorder,
                                    lineWidth: isSelected ? 1.5 : 0.5
                                )
                        )
                }
                .buttonStyle(.spendWiseTappable)
                .disabled(isFuture)
                .accessibilityLabel("\(symbols[month - 1]) \(displayedYear)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
#endif
