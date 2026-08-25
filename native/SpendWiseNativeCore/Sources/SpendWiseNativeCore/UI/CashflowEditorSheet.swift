#if canImport(SwiftUI)
import SwiftUI

// MARK: - CashflowEditorSheet
//
// Where the app learns your month's shape: payday, plus one-off expected
// payments and irregular income. Bills/EMIs/rent already live in the
// recurring engine — this covers everything that isn't a rhythm.
public struct CashflowEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = CashflowMemoryStore.shared

    // New-stream draft
    @State private var streamName = ""
    @State private var streamAmount = ""
    @State private var streamIsMonthly = true
    @State private var streamDay = 1
    @State private var streamWeekday = 6   // Friday
    @State private var showStreamForm = false

    // New-item draft
    @State private var draftName = ""
    @State private var draftAmount = ""
    @State private var draftDate = Date()
    @State private var draftIsIncome = false
    @State private var showExpectedForm = false

    private let currencyCode: String

    /// When opened from the Plan "add income for a sharper answer" nudge, land
    /// straight in the income form — one tap from prompt to action, no hunting
    /// for the little "+".
    public init(currencyCode: String = "USD", startAddingIncome: Bool = false) {
        self.currencyCode = currencyCode
        let hasIncome = !CashflowMemoryStore.shared.profile.effectiveIncomeStreams.isEmpty
        self._showStreamForm = State(initialValue: startAddingIncome && !hasIncome)
    }

    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    incomeSection
                    expectedSection
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.md)
                .padding(.bottom, SpendWiseSpacing.xxl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Cashflow")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
        }
    }

    // MARK: Income streams

    /// Several ways money arrives — a salary on the 1st, freelance every
    /// Friday. The verdict counts down to whichever lands NEXT.
    private var incomeSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            HStack(spacing: SpendWiseSpacing.sm) {
                Text("Income")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Spacer(minLength: 0)
                Button {
                    HapticFeedback.light()
                    withAnimation(SpendWiseAnimation.snappy) { showStreamForm.toggle() }
                } label: {
                    Image(systemName: showStreamForm ? "xmark.circle.fill" : "plus.circle.fill")
                        .font(SpendWiseFont.scaled(size: 20, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                        .minTouchTarget()
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel(showStreamForm ? "Close income form" : "Add income stream")
            }

            let streams = store.profile.effectiveIncomeStreams
            if streams.isEmpty, !showStreamForm {
                Text("When does money arrive? A salary day, a weekly payout — your safe-to-spend counts down to whichever lands next.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(streams.enumerated()), id: \.element.id) { index, stream in
                        if index > 0 {
                            Divider().overlay(SpendWiseColors.separator)
                        }
                        streamRow(stream)
                    }
                }
            }

            if showStreamForm {
                streamForm
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func streamRow(_ stream: IncomeStream) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: "arrow.down.left.circle.fill")
                .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                .foregroundStyle(SpendWiseColors.accentGreen)

            VStack(alignment: .leading, spacing: 1) {
                Text(stream.name)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Text(cadenceLabel(stream.cadence))
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer(minLength: SpendWiseSpacing.md)

            MoneyStatusColumn(
                label: stream.amount == nil ? "varies" : "expected",
                amount: stream.amount,
                currencyCode: currencyCode,
                tint: SpendWiseColors.accentGreen
            )

            Button {
                HapticFeedback.light()
                store.update { profile in
                    var streams = profile.effectiveIncomeStreams
                    streams.removeAll { $0.id == stream.id }
                    profile.incomeStreams = streams
                    profile.paydayDay = profile.primaryPaydayDay
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(SpendWiseFont.scaled(size: 16))
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .minTouchTarget()
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityLabel("Remove \(stream.name)")
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    private var streamForm: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack(spacing: SpendWiseSpacing.md) {
                TextField("Name — e.g. Salary, Freelance", text: $streamName)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .tint(SpendWiseColors.accentBlue)

                TextField("Amount", text: $streamAmount)
                    .font(SpendWiseFont.moneyCallout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .multilineTextAlignment(.trailing)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .tint(SpendWiseColors.accentBlue)
                    .frame(width: 92)
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, 12)
            .background(SpendWiseColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))

            Picker("", selection: $streamIsMonthly) {
                Text("Monthly").tag(true)
                Text("Weekly").tag(false)
            }
            .pickerStyle(.segmented)

            HStack(spacing: SpendWiseSpacing.md) {
                if streamIsMonthly {
                    Picker("Day", selection: $streamDay) {
                        ForEach(1...31, id: \.self) { day in
                            Text("Day \(day)").tag(day)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(SpendWiseColors.accentBlue)
                } else {
                    Picker("Weekday", selection: $streamWeekday) {
                        ForEach(1...7, id: \.self) { weekday in
                            Text(Calendar.current.weekdaySymbols[weekday - 1]).tag(weekday)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(SpendWiseColors.accentBlue)
                }

                Spacer(minLength: 0)

                Button {
                    addStream()
                } label: {
                    Text("Add")
                        .font(SpendWiseFont.caption.weight(.semibold))
                        .foregroundStyle(canAddStream ? .white : SpendWiseColors.textTertiary)
                        .padding(.horizontal, SpendWiseSpacing.lg)
                        .padding(.vertical, 8)
                        .background(canAddStream ? SpendWiseColors.buttonBlue : SpendWiseColors.surfaceActive)
                        .clipShape(Capsule())
                        .minTouchTarget()
                }
                .buttonStyle(.spendWiseTappable)
                .disabled(!canAddStream)
                .accessibilityLabel("Add income stream")
            }
        }
    }

    private var canAddStream: Bool {
        !streamName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func addStream() {
        guard canAddStream else { return }
        HapticFeedback.success()
        let amount = Decimal(moneyInput: streamAmount)
        let cadence: IncomeStream.Cadence = streamIsMonthly
            ? .monthly(day: streamDay)
            : .weekly(weekday: streamWeekday)
        store.update { profile in
            var streams = profile.effectiveIncomeStreams
            streams.append(IncomeStream(
                name: String(streamName.trimmingCharacters(in: .whitespaces).prefix(40)),
                amount: (amount ?? 0) > 0 ? amount : nil,
                cadence: cadence
            ))
            profile.incomeStreams = streams
            // Keep the legacy field aligned for the Budget prediction anchor.
            profile.paydayDay = profile.primaryPaydayDay
        }
        streamName = ""
        streamAmount = ""
        withAnimation(SpendWiseAnimation.snappy) { showStreamForm = false }
    }

    private func cadenceLabel(_ cadence: IncomeStream.Cadence) -> String {
        switch cadence {
        case .monthly(let day):
            return "Monthly · day \(day)"
        case .weekly(let weekday):
            let index = min(max(weekday, 1), 7) - 1
            return "Every \(Calendar.current.weekdaySymbols[index])"
        }
    }

    // MARK: Expected items

    /// One surface for one-offs: a header with an add toggle, the list of what
    /// you've entered, and the add form only when you ask for it — so the sheet
    /// isn't two walls of forms the moment it opens.
    private var expectedSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            HStack(spacing: SpendWiseSpacing.sm) {
                Text("One-offs this month")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Spacer(minLength: 0)
                Button {
                    HapticFeedback.light()
                    withAnimation(SpendWiseAnimation.snappy) { showExpectedForm.toggle() }
                } label: {
                    Image(systemName: showExpectedForm ? "xmark.circle.fill" : "plus.circle.fill")
                        .font(SpendWiseFont.scaled(size: 20, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                        .minTouchTarget()
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel(showExpectedForm ? "Close one-off form" : "Add a one-off")
            }

            let items = store.profile.expectedItems.sorted(by: { $0.date < $1.date })
            if items.isEmpty, !showExpectedForm {
                Text("A car service, a freelance payment — one-offs you know are coming shape your safe-to-spend until they happen.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            } else if !items.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Divider().overlay(SpendWiseColors.separator)
                        }
                        expectedRow(item)
                    }
                }
            }

            if showExpectedForm {
                addItemForm
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func expectedRow(_ item: ExpectedCashflowItem) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: item.isIncome ? "arrow.down.left.circle.fill" : "arrow.up.right.circle.fill")
                .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                .foregroundStyle(item.isIncome ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)

            Text(item.name)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(1)

            Spacer(minLength: SpendWiseSpacing.md)

            MoneyStatusColumn(
                label: item.date.formatted(.dateTime.month(.abbreviated).day()),
                amount: item.amount,
                currencyCode: currencyCode,
                tint: item.isIncome ? SpendWiseColors.accentGreen : SpendWiseColors.textPrimary
            )

            Button {
                HapticFeedback.light()
                store.update { profile in
                    profile.expectedItems.removeAll { $0.id == item.id }
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(SpendWiseFont.scaled(size: 16))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityLabel("Remove \(item.name)")
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    // MARK: Add item

    private var addItemForm: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack(spacing: SpendWiseSpacing.md) {
                TextField("Name — e.g. Car service", text: $draftName)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .tint(SpendWiseColors.accentBlue)

                TextField("0", text: $draftAmount)
                    .font(SpendWiseFont.moneyCallout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .multilineTextAlignment(.trailing)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .tint(SpendWiseColors.accentBlue)
                    .frame(width: 92)
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, 12)
            .background(SpendWiseColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))

            HStack(spacing: SpendWiseSpacing.md) {
                DatePicker("", selection: $draftDate, in: Date()..., displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .tint(SpendWiseColors.accentBlue)

                Picker("", selection: $draftIsIncome) {
                    Text("Payment").tag(false)
                    Text("Income").tag(true)
                }
                .pickerStyle(.segmented)

                Button {
                    addDraft()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(SpendWiseFont.scaled(size: 26, weight: .semibold))
                        .foregroundStyle(canAdd ? SpendWiseColors.accentBlue : SpendWiseColors.textTertiary)
                }
                .buttonStyle(.spendWiseTappable)
                .disabled(!canAdd)
                .accessibilityLabel("Add expected item")
            }
        }
    }

    private var canAdd: Bool {
        !draftName.trimmingCharacters(in: .whitespaces).isEmpty
            && (Decimal(moneyInput: draftAmount) ?? 0) > 0
    }

    private func addDraft() {
        guard let amount = Decimal(moneyInput: draftAmount),
              amount > 0 else { return }
        HapticFeedback.success()
        store.update { profile in
            profile.expectedItems.append(
                ExpectedCashflowItem(
                    name: draftName.trimmingCharacters(in: .whitespaces),
                    amount: amount,
                    date: draftDate,
                    isIncome: draftIsIncome
                )
            )
        }
        draftName = ""
        draftAmount = ""
        draftIsIncome = false
        withAnimation(SpendWiseAnimation.snappy) { showExpectedForm = false }
    }
}
#endif
