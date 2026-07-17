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

    // New-item draft
    @State private var draftName = ""
    @State private var draftAmount = ""
    @State private var draftDate = Date()
    @State private var draftIsIncome = false

    private let currencyCode: String

    public init(currencyCode: String = "USD") {
        self.currencyCode = currencyCode
    }

    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    paydaySection
                    expectedSection
                    addItemSection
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
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
        }
    }

    // MARK: Payday

    private var paydaySection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text("PAYDAY")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .tracking(1.2)

            Text("The day money arrives. Your safe-to-spend counts down to it instead of a generic month end.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)

            Picker("Payday", selection: paydayBinding) {
                Text("Not set").tag(0)
                ForEach(1...31, id: \.self) { day in
                    Text("Day \(day)").tag(day)
                }
            }
            .pickerStyle(.wheel)
            .frame(height: 108)
            .clipped()
        }
    }

    private var paydayBinding: Binding<Int> {
        Binding(
            get: { store.profile.paydayDay ?? 0 },
            set: { newValue in
                HapticFeedback.selection()
                store.update { $0.paydayDay = newValue == 0 ? nil : newValue }
            }
        )
    }

    // MARK: Expected items

    private var expectedSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text("EXPECTED THIS MONTH")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .tracking(1.2)

            if store.profile.expectedItems.isEmpty {
                Text("One-off payments or income you know are coming — a car service, a freelance payment. They shape your safe-to-spend until they happen.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.profile.expectedItems.sorted(by: { $0.date < $1.date }).enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Divider().overlay(SpendWiseColors.separator)
                        }
                        expectedRow(item)
                    }
                }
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

    private var addItemSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("ADD EXPECTED ITEM")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .tracking(1.2)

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
            && (Decimal(string: draftAmount.replacingOccurrences(of: ",", with: "")) ?? 0) > 0
    }

    private func addDraft() {
        guard let amount = Decimal(string: draftAmount.replacingOccurrences(of: ",", with: "")),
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
    }
}
#endif
